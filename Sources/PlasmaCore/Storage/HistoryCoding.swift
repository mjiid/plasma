import Foundation

/// The JSON written to history.json and the log. It matches what earlier versions wrote, so an
/// existing history opens unchanged: `{"next_id":…,"clips":[…]}`, and each log line one op such
/// as `{"Add":{…}}` or `"Clear"`.
enum HistoryCoding {
    static func encode(_ h: History, logPrefix: String? = nil) -> Data {
        Data(SnapshotJSON.write(h, logPrefix: logPrefix))
    }

    private struct Stored: Decodable {
        struct StoredClip: Decodable {
            var id: UInt64
            var text: String
            var pinned: Bool?
            var app: String?
            var at: UInt64?
            var kind: UInt64?
        }
        var next_id: UInt64?
        var log_prefix: String?
        var clips: [StoredClip]
    }

    /// Read directly when the file is as Plasma writes it; otherwise with Codable (native strings,
    /// which search reads several times faster than bridged ones); and a file neither can read
    /// whole is read clip by clip, skipping what's damaged.
    static func decode(_ data: Data) -> History? { decodeChecked(data)?.history }

    struct Snapshot {
        let history: History
        let complete: Bool
        let logPrefix: String?

        /// `complete` is false when damaged rows, or a damaged next id, were left out.
        init(_ clips: [Clip], nextId: UInt64?, prefix: String?, complete: Bool = true) {
            self.history = History(clips: clips, nextId: nextId ?? 1)
            self.complete = complete && history.clips.count == clips.count && nextId.map(History.validID) == true
            self.logPrefix = prefix
        }
    }

    static func decodeChecked(_ data: Data) -> Snapshot? {
        if let s = data.withUnsafeBytes({ SnapshotJSON.read($0.bindMemory(to: UInt8.self)) }) {
            return Snapshot(s.clips, nextId: s.nextId, prefix: s.logPrefix)
        }
        if let s = try? JSONDecoder().decode(Stored.self, from: data) {
            let clips = s.clips.map {
                Clip(id: $0.id, text: $0.text, pinned: $0.pinned ?? false, app: $0.app ?? "", at: $0.at ?? 0,
                     kind: Clip.Kind(rawValue: $0.kind ?? 0) ?? .text)
            }
            return Snapshot(clips, nextId: s.next_id ?? 1, prefix: s.log_prefix)
        }
        guard let doc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = doc["clips"] as? [Any] else { return nil }
        let clips = rows.compactMap { ($0 as? [String: Any]).flatMap(clip) }
        return Snapshot(clips, nextId: uint(doc["next_id"], fallback: 1), prefix: doc["log_prefix"] as? String,
                        complete: clips.count == rows.count)
    }

    /// Lines logged since 1.0.1 carry `"v":2`, which older readers ignore: replay tells them from
    /// 1.0.0's, whose adds followed its own rules.
    static func encode(_ op: Op) -> Data {
        let (name, fields): (String, [String: Any]) = switch op {
        case let .add(id, text, app, at, kind): ("Add", ["id": id, "text": text, "app": app, "at": at, "kind": kind.rawValue])
        case let .pin(id, on): ("Pin", ["id": id, "on": on])
        case let .delete(id): ("Delete", ["id": id])
        case let .restore(clip, pos): ("Restore", ["clip": object(clip), "pos": pos])
        case let .clear(before): ("Clear", ["before": before])
        case let .retext(id, text): ("Retext", ["id": id, "text": text])
        }
        var body = fields
        body["v"] = 2
        return (try? JSONSerialization.data(withJSONObject: [name: body], options: [.withoutEscapingSlashes])) ?? Data()
    }

    static func decodeOp(_ data: Data) -> Op? { decodeRecord(data)?.op }

    /// The op on a log line, and whether 1.0.0 logged it.
    static func decodeRecord(_ data: Data) -> (op: Op, legacy: Bool)? {
        let doc = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        if let name = doc as? String { return name == "Clear" ? (.clear(before: .max), false) : nil }
        guard let tagged = doc as? [String: Any], tagged.count == 1, let (name, body) = tagged.first,
              let b = body as? [String: Any], let op = operation(name, b) else { return nil }
        return (op, b["v"] == nil)
    }

    private static func operation(_ name: String, _ b: [String: Any]) -> Op? {
        switch name {
        case "Add":
            guard let c = clip(b) else { return nil }
            return .add(id: c.id, text: c.text, app: c.app, at: c.at, kind: c.kind)
        case "Pin":
            guard let id = clipID(b["id"]), let on = b["on"] as? Bool else { return nil }
            return .pin(id: id, on: on)
        case "Delete": return clipID(b["id"]).map { .delete(id: $0) }
        case "Restore":
            guard let c = (b["clip"] as? [String: Any]).flatMap(clip), let pos = uint(b["pos"]).flatMap(Int.init(exactly:)) else { return nil }
            return .restore(clip: c, pos: pos)
        case "Retext":
            guard let id = clipID(b["id"]), let text = b["text"] as? String else { return nil }
            return .retext(id: id, text: text)
        case "Clear": return uint(b["before"]).map { .clear(before: $0) }
        default: return nil
        }
    }

    private static func object(_ c: Clip) -> [String: Any] {
        ["id": c.id, "text": c.text, "pinned": c.pinned, "app": c.app, "at": c.at, "kind": c.kind.rawValue]
    }

    private static func clip(_ o: [String: Any]) -> Clip? {
        guard let id = clipID(o["id"]), let text = o["text"] as? String, let at = uint(o["at"], fallback: 0),
              let kind = uint(o["kind"], fallback: 0).flatMap(Clip.Kind.init(rawValue:)) else { return nil }
        return Clip(id: id, text: text, pinned: o["pinned"] as? Bool ?? false, app: o["app"] as? String ?? "", at: at, kind: kind)
    }

    private static func clipID(_ value: Any?) -> UInt64? {
        guard let id = uint(value), History.validID(id) else { return nil }
        return id
    }

    private static func uint(_ value: Any?, fallback: UInt64? = nil) -> UInt64? {
        guard let value, !(value is NSNull) else { return fallback }
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return UInt64(exactly: n)
    }
}
