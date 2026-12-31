import Foundation

/// The history on disk: history.json (a snapshot) plus history.log (changes appended since, one
/// line each, so a copy writes one short line instead of the whole history). The log is folded
/// into the snapshot every `compactAt` changes and at launch.
///
/// A file that can't be read is copied aside (`*.unreadable`, never overwritten) before starting
/// fresh, so nothing ever replaces someone's history.
public final class HistoryStore {
    public static let compactAt = 500

    public let dir: URL
    public let sealer: Sealer
    private var logged = 0

    public init(dir: URL, sealer: Sealer) {
        self.dir = dir
        self.sealer = sealer
    }

    /// `~/Library/Application Support/Plasma`, following `$HOME` so tests can point it elsewhere.
    public static func defaultDir() -> URL {
        let home = ProcessInfo.processInfo.environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/Plasma")
    }

    var snapshotURL: URL { dir.appendingPathComponent("history.json") }
    var logURL: URL { dir.appendingPathComponent("history.log") }
    public var imagesDir: URL { dir.appendingPathComponent("images") }

    public struct Loaded {
        public var history: History
        /// False when a file couldn't be read and was copied aside.
        public var intact: Bool
        /// False when an unreadable file couldn't be copied aside either: then nothing may be saved,
        /// or the only copy of that history would be replaced.
        public var safeToSave = true
    }

    public func load() -> Loaded {
        var intact = true
        var history = History()
        if FileManager.default.fileExists(atPath: snapshotURL.path) {
            if let text = try? String(contentsOf: snapshotURL, encoding: .utf8),
               let plain = sealer.open(text: text), let h = HistoryCoding.decode(Data(plain.utf8)) {
                history = h
            } else {
                intact = false
                if !keepAside(snapshotURL) { return Loaded(history: history, intact: false, safeToSave: false) }
            }
        }
        guard let data = try? Data(contentsOf: logURL) else { return Loaded(history: history, intact: intact) }
        guard let text = String(data: data, encoding: .utf8) else {
            return Loaded(history: history, intact: false, safeToSave: keepAside(logURL))
        }
        let lines = text.split(separator: "\n")
        var ops: [Op] = [], keptAside = false
        for (i, line) in lines.enumerated() {
            if let plain = sealer.open(text: String(line)), let op = HistoryCoding.decodeOp(Data(plain.utf8)) {
                ops.append(op)
            } else if i + 1 < lines.count, !keptAside {
                // A crash mid-append leaves at most a torn last line; anything else is kept aside,
                // and the good lines after it are still replayed.
                if !keepAside(logURL) { return Loaded(history: history, intact: false, safeToSave: false) }
                keptAside = true
                intact = false
            }
        }
        // A crash between writing history.json and emptying the log leaves a log the snapshot
        // already includes. Its adds are then older than the snapshot's next id; replaying it
        // would redo a clear and drop what was added after it.
        if ops.contains(where: { if case let .add(id, _, _, _, _) = $0 { id < history.nextId } else { false } }) {
            return Loaded(history: history, intact: intact)
        }
        for op in ops { history.apply(op) }
        return Loaded(history: history, intact: intact)
    }

    /// Whether changes are waiting in the log, or history.json is still unencrypted.
    public var needsCompaction: Bool {
        let logSize = (try? FileManager.default.attributesOfItem(atPath: logURL.path)[.size] as? Int) ?? 0
        let first = (try? FileHandle(forReadingFrom: snapshotURL))?.readData(ofLength: 1)
        return logSize > 0 || first == Data("{".utf8)
    }

    /// Saves the whole history, replacing the file in one step so a crash can't leave half of
    /// it, then empties the log it now includes.
    public func save(_ h: History) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let text = sealer.seal(text: String(decoding: HistoryCoding.encode(h), as: UTF8.self)) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try Data(text.utf8).write(to: snapshotURL, options: .atomic)
        do {
            try Data().write(to: logURL, options: .atomic)
        } catch {
            // The log now repeats what history.json holds, and a launch would skip it whole, newer
            // lines too: so append nothing to it, and save in full until it can be emptied.
            logged = HistoryStore.compactAt
            throw error
        }
        logged = 0
    }

    /// Appends `op` to the log, or saves the whole history when the log is due for folding or
    /// can't be appended to.
    public func record(_ op: Op, in h: History) throws {
        if logged < HistoryStore.compactAt, append(op) {
            logged += 1
        } else {
            try save(h)
        }
    }

    /// Logs a batch of changes already applied to `h`; saves once instead if they'd overrun the log.
    public func record(_ ops: [Op], in h: History) throws {
        guard logged + ops.count <= HistoryStore.compactAt else { return try save(h) }
        for op in ops {
            guard append(op) else { return try save(h) }
            logged += 1
        }
    }

    private func append(_ op: Op) -> Bool {
        guard let sealed = sealer.seal(text: String(decoding: HistoryCoding.encode(op), as: UTF8.self)) else { return false }
        let line = sealed + "\n"
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: logURL.path) {
            return FileManager.default.createFile(atPath: logURL.path, contents: Data(line.utf8))
        }
        guard let h = FileHandle(forWritingAtPath: logURL.path) else { return false }
        defer { try? h.close() }
        do {
            try h.seekToEnd()
            try h.write(contentsOf: Data(line.utf8))
            return true
        } catch {
            return false
        }
    }

    /// Whether a history file was copied aside unread. Its images are kept while it's there.
    public var hasAside: Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.contains { $0.contains(".unreadable") }
    }

    /// Copies `file` aside, never over an earlier copy: a second one gets its own number.
    /// Whether the copy was made.
    func keepAside(_ file: URL) -> Bool {
        var to = file.appendingPathExtension("unreadable")
        var n = 2
        while FileManager.default.fileExists(atPath: to.path) {
            to = file.appendingPathExtension("unreadable.\(n)")
            n += 1
        }
        return (try? FileManager.default.copyItem(at: file, to: to)) != nil
    }

    // MARK: images and formatting files

    public func writeFile(_ data: Data, to url: URL) -> Bool {
        try? FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        guard let sealed = sealer.sealFile(data) else { return false }
        return (try? sealed.write(to: url, options: .atomic)) != nil
    }

    public func readFile(_ url: URL) -> Data? {
        (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap(sealer.openFile)
    }
}
