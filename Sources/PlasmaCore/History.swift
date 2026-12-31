import Dispatch
import Foundation

/// The clipboard history: every copy, newest first, kept until you delete it.
///
/// Alongside `clips` it keeps, per clip, what search and the list need (`meta`), and an index from
/// text to clip, so adding a copy and searching never re-scan text they don't have to.
public struct History: Sendable {
    public private(set) var clips: [Clip] = []
    public private(set) var meta: [ClipMeta] = []
    public private(set) var nextId: UInt64 = 1
    /// Bumped on every change, so a narrowed search knows when its matches are stale.
    public private(set) var version: UInt64 = 0
    private var idOfText: [TextKey: UInt64] = [:]
    /// Every app clips came from, once each; `ClipMeta.app` points here.
    public private(set) var apps: [String] = []
    private var appIds: [String: Int32] = [:]

    public init() {}

    public init(clips: [Clip], nextId: UInt64) {
        self.clips = clips
        self.nextId = max(nextId, (clips.map(\.id).max() ?? 0) + 1)
        reindex()
    }

    private mutating func reindex() {
        apps = []
        appIds = [:]
        var ids = [Int32]()
        ids.reserveCapacity(clips.count)
        for c in clips { ids.append(appId(c.app)) }
        meta = History.metas(clips, ids)
        idOfText = Dictionary(clips.map { (TextKey($0.text), $0.id) }, uniquingKeysWith: { first, _ in first })
        version &+= 1
    }

    private mutating func appId(_ app: String) -> Int32 {
        if let id = appIds[app] { return id }
        let id = Int32(apps.count)
        apps.append(app)
        appIds[app] = id
        return id
    }

    /// The meta of every clip, on all cores for big histories.
    private static func metas(_ clips: [Clip], _ apps: [Int32]) -> [ClipMeta] {
        guard clips.count >= Search.parallelFrom else { return zip(clips, apps).map { ClipMeta($0, app: $1) } }
        return [ClipMeta](unsafeUninitializedCapacity: clips.count) { buf, count in
            nonisolated(unsafe) let out = buf
            let chunks = ProcessInfo.processInfo.activeProcessorCount * 4
            let size = (clips.count + chunks - 1) / chunks
            DispatchQueue.concurrentPerform(iterations: chunks) { c in
                // With many cores the last chunks can start past the end.
                for i in min(c * size, clips.count)..<min((c + 1) * size, clips.count) { (out.baseAddress! + i).initialize(to: ClipMeta(clips[i], app: apps[i])) }
            }
            count = clips.count
        }
    }

    // MARK: reading

    public func index(of id: UInt64) -> Int? { clips.firstIndex { $0.id == id } }
    public func find(_ id: UInt64) -> Clip? { index(of: id).map { clips[$0] } }

    /// The image clip whose PNG is `name`.
    public func image(named name: String) -> Clip? {
        clips.first { $0.kind == .image && $0.imageName == name }
    }

    /// The PNGs the history still uses.
    public var imageNames: Set<String> { Set(clips.lazy.filter { $0.kind == .image }.map(\.imageName)) }

    /// Unpinned clips copied before `before` (Unix seconds): the ones "Keep history" lets go.
    /// Clips with no time (saved by old versions) are kept.
    public func expired(before: UInt64) -> [UInt64] {
        clips.filter { !$0.pinned && $0.at > 0 && $0.at < before }.map(\.id)
    }

    /// Unpinned text clips copied before `before` that are passwords or keys.
    public func staleSecrets(before: UInt64) -> [UInt64] {
        zip(clips, meta).filter { c, m in !c.pinned && c.kind == .text && c.at > 0 && c.at < before && m.flags.contains(.secret) }
            .map { $0.0.id }
    }

    // MARK: changing

    /// Adds a copy at the top. A copy of text already there moves it to the top (keeping its pin)
    /// instead of repeating it; blank copies are ignored. Answers whether anything changed.
    @discardableResult
    public mutating func add(_ text: String, app: String = "", at: UInt64 = 0, kind: Clip.Kind = .text) -> Bool {
        if text.allSatisfy(\.isWhitespace) { return false }
        if clips.first?.text == text { return false }
        var pinned = false
        if let old = idOfText[TextKey(text)], let i = index(of: old) {
            pinned = clips[i].pinned
            clips.remove(at: i)
            meta.remove(at: i)
        }
        let clip = Clip(id: nextId, text: text, pinned: pinned, app: app, at: at, kind: kind)
        clips.insert(clip, at: 0)
        meta.insert(ClipMeta(clip, app: appId(app)), at: 0)
        idOfText[TextKey(text)] = nextId
        nextId += 1
        version &+= 1
        return true
    }

    public mutating func delete(_ id: UInt64) {
        guard let i = index(of: id) else { return }
        forget(i)
        version &+= 1
    }

    /// Deletes every clip in `ids` in one pass: a prune or a sweep can remove thousands at once.
    public mutating func delete(_ ids: Set<UInt64>) {
        guard !ids.isEmpty else { return }
        var keptClips: [Clip] = [], keptMeta: [ClipMeta] = []
        keptClips.reserveCapacity(clips.count)
        keptMeta.reserveCapacity(clips.count)
        for (c, m) in zip(clips, meta) {
            if ids.contains(c.id) {
                let k = TextKey(c.text)
                if idOfText[k] == c.id { idOfText[k] = nil }
            } else {
                keptClips.append(c)
                keptMeta.append(m)
            }
        }
        clips = keptClips
        meta = keptMeta
        version &+= 1
    }

    private mutating func forget(_ i: Int) {
        let k = TextKey(clips[i].text)
        if idOfText[k] == clips[i].id { idOfText[k] = nil }
        clips.remove(at: i)
        meta.remove(at: i)
    }

    /// Puts a deleted clip back where it was, unless it's already there.
    public mutating func restore(_ clip: Clip, at pos: Int) {
        guard index(of: clip.id) == nil else { return }
        let at = min(pos, clips.count)
        clips.insert(clip, at: at)
        meta.insert(ClipMeta(clip, app: appId(clip.app)), at: at)
        idOfText[TextKey(clip.text)] = clip.id
        version &+= 1
    }

    public mutating func setPinned(_ id: UInt64, _ on: Bool) {
        guard let i = index(of: id) else { return }
        clips[i].pinned = on
        version &+= 1
    }

    /// Replaces a clip's text: an image's, once the text in it has been read.
    public mutating func retext(_ id: UInt64, _ text: String) {
        guard let i = index(of: id) else { return }
        let k = TextKey(clips[i].text)
        if idOfText[k] == id { idOfText[k] = nil }
        clips[i].text = text
        meta[i] = ClipMeta(clips[i], app: meta[i].app)
        idOfText[TextKey(text)] = id
        version &+= 1
    }

    /// Removes every clip that isn't pinned.
    public mutating func clear() {
        clips.removeAll { !$0.pinned }
        reindex()
    }

    /// Replays a change from the log. Replaying one twice is harmless: an add the history already
    /// has is skipped.
    public mutating func apply(_ op: Op) {
        switch op {
        case let .add(id, text, app, at, kind):
            guard id >= nextId else { return }
            nextId = id
            add(text, app: app, at: at, kind: kind)
        case let .pin(id, on): setPinned(id, on)
        case let .delete(id): delete(id)
        case let .restore(clip, pos): restore(clip, at: pos)
        case .clear: clear()
        case let .retext(id, text): retext(id, text)
        }
    }
}

/// One change to the history, as the log on disk records it.
public enum Op: Equatable, Sendable {
    case add(id: UInt64, text: String, app: String, at: UInt64, kind: Clip.Kind)
    case pin(id: UInt64, on: Bool)
    case delete(id: UInt64)
    /// Undoes a delete: puts `clip` back at `pos`.
    case restore(clip: Clip, pos: Int)
    case clear
    case retext(id: UInt64, text: String)
}

extension History: Equatable {
    /// Same clips and ids; the indexes and version are derived and don't count.
    public static func == (a: History, b: History) -> Bool { a.clips == b.clips && a.nextId == b.nextId }
}

/// A text as a dictionary key, hashed and compared by its UTF-8 bytes: `String`'s own hashing
/// normalizes Unicode first, which made indexing a big history several times slower.
private struct TextKey: Hashable {
    let text: String
    let hash: Int

    init(_ text: String) {
        var text = text
        var h = Hasher()
        text.withUTF8 { h.combine(bytes: UnsafeRawBufferPointer($0)) }
        self.text = text
        hash = h.finalize()
    }

    func hash(into hasher: inout Hasher) { hasher.combine(hash) }
    static func == (a: TextKey, b: TextKey) -> Bool { a.hash == b.hash && a.text.utf8.elementsEqual(b.text.utf8) }
}
