import Foundation
import Synchronization

/// The clipboard history: every copy, newest first, kept until you delete it.
///
/// Alongside `clips` it keeps, per clip, what search and the list need (`meta`), and an index from
/// text to clip, so adding a copy and searching never re-scan text they don't have to.
public struct History: Sendable {
    public private(set) var clips: [Clip] = []
    public private(set) var meta: [ClipMeta] = []
    public private(set) var nextId: UInt64 = 1
    /// Bumped on every change, so a narrowed search knows when its matches are stale. Taken from
    /// one counter for all histories: two copies of a history edited apart never share one.
    private static let revisions = Atomic<UInt64>(0)
    private static func newVersion() -> UInt64 { revisions.wrappingAdd(1, ordering: .relaxed).newValue }
    public private(set) var version = History.newVersion()
    private var idOfText: [TextKey: UInt64] = [:]
    /// Every app clips came from, once each; `ClipMeta.app` points here.
    public private(set) var apps: [String] = []
    private var appIds: [String: Int32] = [:]

    public init() {}

    /// An id a stored clip can have: leaves room for the next id and for Clear's bound.
    static func validID(_ id: UInt64) -> Bool { id > 0 && id < UInt64.max - 1 }

    public init(clips: [Clip], nextId: UInt64) {
        var seen = Set<UInt64>()
        seen.reserveCapacity(clips.count)
        self.clips = clips.filter { History.validID($0.id) && seen.insert($0.id).inserted }
        self.nextId = max(History.validID(nextId) ? nextId : 1, (seen.max() ?? 0) + 1)
        reindex()
    }

    private mutating func reindex() {
        apps = []
        appIds = [:]
        var ids = [Int32]()
        ids.reserveCapacity(clips.count)
        for c in clips { ids.append(appId(c.app)) }
        meta = History.metas(clips, ids)
        idOfText = Dictionary(clips.map { (TextKey($0.text, $0.kind), $0.id) }, uniquingKeysWith: { first, _ in first })
        version = History.newVersion()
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


    /// Unpinned clips copied before `before` (Unix seconds): the ones "Keep history" lets go.
    /// Clips with no time (saved by old versions) are kept.
    public func expired(before: UInt64) -> [UInt64] {
        clips.filter { !$0.pinned && $0.at > 0 && $0.at < before }.map(\.id)
    }

    // MARK: changing

    /// Adds a copy at the top. A copy of text already there moves it to the top (keeping its pin,
    /// taking the new time and app) instead of repeating it; blank copies are ignored. Answers whether anything changed.
    @discardableResult
    public mutating func add(_ text: String, app: String = "", at: UInt64 = 0, kind: Clip.Kind = .text) -> Bool {
        guard !text.allSatisfy(\.isWhitespace) else { return false }
        var clip = Clip(id: nextId, text: text, app: app, at: at, kind: kind)
        let key = TextKey(text, kind)
        if let old = idOfText[key], let i = index(of: old) {
            let previous = clips[i]
            // The same image again keeps the text already read from it.
            if kind == .image, previous.imageRead, !clip.imageRead { clip.text = previous.text }
            clip.pinned = previous.pinned
            clips.remove(at: i)
            meta.remove(at: i)
        }
        clips.insert(clip, at: 0)
        meta.insert(ClipMeta(clip, app: appId(app)), at: 0)
        idOfText[key] = nextId
        nextId += 1
        version = History.newVersion()
        return true
    }

    public mutating func delete(_ id: UInt64) {
        guard let i = index(of: id) else { return }
        forget(i)
        version = History.newVersion()
    }

    /// Deletes every clip in `ids` in one pass: a prune or a sweep can remove thousands at once.
    public mutating func delete(_ ids: Set<UInt64>) {
        guard !ids.isEmpty else { return }
        var keptClips: [Clip] = [], keptMeta: [ClipMeta] = []
        keptClips.reserveCapacity(clips.count)
        keptMeta.reserveCapacity(clips.count)
        for (c, m) in zip(clips, meta) {
            if ids.contains(c.id) {
                let k = TextKey(c.text, c.kind)
                if idOfText[k] == c.id { idOfText[k] = nil }
            } else {
                keptClips.append(c)
                keptMeta.append(m)
            }
        }
        clips = keptClips
        meta = keptMeta
        version = History.newVersion()
    }

    private mutating func forget(_ i: Int) {
        let k = TextKey(clips[i].text, clips[i].kind)
        if idOfText[k] == clips[i].id { idOfText[k] = nil }
        clips.remove(at: i)
        meta.remove(at: i)
    }

    /// Puts a deleted clip back where it was, unless it's already there, or copied again since.
    public mutating func restore(_ clip: Clip, at pos: Int) {
        let key = TextKey(clip.text, clip.kind)
        guard index(of: clip.id) == nil, idOfText[key] == nil else { return }
        let at = min(pos, clips.count)
        clips.insert(clip, at: at)
        meta.insert(ClipMeta(clip, app: appId(clip.app)), at: at)
        idOfText[key] = clip.id
        nextId = max(nextId, clip.id + 1)  // recovered on its own, its id must not be given out again
        version = History.newVersion()
    }

    public mutating func setPinned(_ id: UInt64, _ on: Bool) {
        guard let i = index(of: id) else { return }
        clips[i].pinned = on
        version = History.newVersion()
    }

    /// Replaces a clip's text: an image's, once the text in it has been read.
    public mutating func retext(_ id: UInt64, _ text: String) {
        guard let i = index(of: id) else { return }
        let k = TextKey(clips[i].text, clips[i].kind)
        if idOfText[k] == id { idOfText[k] = nil }
        clips[i].text = text
        meta[i] = ClipMeta(clips[i], app: meta[i].app)
        idOfText[TextKey(text, clips[i].kind)] = id
        version = History.newVersion()
    }

    /// Removes every clip that isn't pinned and whose id is below `before`: replaying a clear
    /// again then can't take clips added after it.
    public mutating func clear(before: UInt64 = .max) {
        clips.removeAll { !$0.pinned && $0.id < before }
        reindex()
    }

    /// Replays a change from the log. An add the history already has is skipped.
    public mutating func apply(_ op: Op) {
        switch op {
        case let .add(id, text, app, at, kind):
            guard id >= nextId else { return }
            nextId = id
            add(text, app: app, at: at, kind: kind)
        case let .pin(id, on): setPinned(id, on)
        case let .delete(id): delete(id)
        case let .restore(clip, pos): restore(clip, at: pos)
        case let .clear(before): clear(before: before)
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
    /// Clears the unpinned clips below `before` (`.max` in logs of older versions).
    case clear(before: UInt64)
    case retext(id: UInt64, text: String)
}

extension History: Equatable {
    /// Same clips and ids; the indexes and version are derived and don't count.
    public static func == (a: History, b: History) -> Bool { a.clips == b.clips && a.nextId == b.nextId }
}

/// A clip's kind and content (the PNG name for images, whose text grows once it's read): a file
/// and its path copied as text stay two clips. The text is hashed and compared by its UTF-8
/// bytes: `String`'s own hashing normalizes Unicode first, which made indexing a big history
/// several times slower.
private struct TextKey: Hashable {
    let text: String
    let kind: Clip.Kind
    let hash: Int

    init(_ text: String, _ kind: Clip.Kind) {
        let name = kind == .image ? Clip.pngName(text) : ""
        var text = name.isEmpty ? text : name
        var h = Hasher()
        text.withUTF8 { h.combine(bytes: UnsafeRawBufferPointer($0)) }
        h.combine(kind)
        self.text = text
        self.kind = kind
        hash = h.finalize()
    }

    func hash(into hasher: inout Hasher) { hasher.combine(hash) }
    static func == (a: TextKey, b: TextKey) -> Bool { a.hash == b.hash && a.kind == b.kind && a.text.utf8.elementsEqual(b.text.utf8) }
}
