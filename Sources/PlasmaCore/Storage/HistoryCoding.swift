import Foundation

/// The JSON written to history.json and the log. It matches what earlier versions wrote, so an
/// existing history opens unchanged: `{"next_id":…,"clips":[…]}`, and each log line one op such
/// as `{"Add":{…}}` or `"Clear"`.
enum HistoryCoding {
    static func encode(_ h: History) -> Data {
        Data(SnapshotJSON.write(h))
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
        var clips: [StoredClip]
    }

    /// Read directly when the file is as Plasma writes it; otherwise with Codable (native strings,
    /// which search reads several times faster than bridged ones); and a file neither can read
    /// whole is read clip by clip, skipping what's damaged.
    static func decode(_ data: Data) -> History? { decodeChecked(data)?.history }

    /// `complete` is false when damaged clips were skipped.
    static func decodeChecked(_ data: Data) -> (history: History, complete: Bool)? {
        if let s = data.withUnsafeBytes({ SnapshotJSON.read($0.bindMemory(to: UInt8.self)) }) {
            return (History(clips: s.clips, nextId: s.nextId), true)
        }
        if let s = try? JSONDecoder().decode(Stored.self, from: data) {
            let clips = s.clips.map {
                Clip(id: $0.id, text: $0.text, pinned: $0.pinned ?? false, app: $0.app ?? "", at: $0.at ?? 0,
                     kind: Clip.Kind(rawValue: $0.kind ?? 0) ?? .text)
            }
            return (History(clips: clips, nextId: s.next_id ?? 1), true)
        }
        guard let doc = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = doc["clips"] as? [Any] else { return nil }
        let clips = rows.compactMap { ($0 as? [String: Any]).flatMap(clip) }
        return (History(clips: clips, nextId: uint(doc["next_id"]) ?? 1), clips.count == rows.count)
    }

    static func encode(_ op: Op) -> Data {
        let doc: Any = switch op {
        case let .add(id, text, app, at, kind): ["Add": ["id": id, "text": text, "app": app, "at": at, "kind": kind.rawValue]]
        case let .pin(id, on): ["Pin": ["id": id, "on": on]]
        case let .delete(id): ["Delete": ["id": id]]
        case let .restore(clip, pos): ["Restore": ["clip": object(clip), "pos": pos]]
        case let .clear(before): ["Clear": ["before": before]]
        case let .retext(id, text): ["Retext": ["id": id, "text": text]]
        }
        return (try? JSONSerialization.data(withJSONObject: doc, options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data()
    }

    static func decodeOp(_ data: Data) -> Op? {
        let doc = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        if let name = doc as? String { return name == "Clear" ? .clear(before: .max) : nil }
        guard let tagged = doc as? [String: Any], tagged.count == 1, let (name, body) = tagged.first else { return nil }
        if name == "Clear" { return .clear(before: uint((body as? [String: Any])?["before"]) ?? .max) }
        guard let b = body as? [String: Any] else { return nil }
        switch name {
        case "Add":
            guard let id = uint(b["id"]), let text = b["text"] as? String else { return nil }
            return .add(id: id, text: text, app: b["app"] as? String ?? "", at: uint(b["at"]) ?? 0,
                        kind: Clip.Kind(rawValue: uint(b["kind"]) ?? 0) ?? .text)
        case "Pin":
            guard let id = uint(b["id"]), let on = b["on"] as? Bool else { return nil }
            return .pin(id: id, on: on)
        case "Delete": return uint(b["id"]).map { .delete(id: $0) }
        case "Restore":
            guard let c = (b["clip"] as? [String: Any]).flatMap(clip), let pos = uint(b["pos"]) else { return nil }
            return .restore(clip: c, pos: Int(pos))
        case "Retext":
            guard let id = uint(b["id"]), let text = b["text"] as? String else { return nil }
            return .retext(id: id, text: text)
        default: return nil
        }
    }

    private static func object(_ c: Clip) -> [String: Any] {
        ["id": c.id, "text": c.text, "pinned": c.pinned, "app": c.app, "at": c.at, "kind": c.kind.rawValue]
    }

    private static func clip(_ o: [String: Any]) -> Clip? {
        guard let id = uint(o["id"]), let text = o["text"] as? String else { return nil }
        return Clip(id: id, text: text, pinned: o["pinned"] as? Bool ?? false, app: o["app"] as? String ?? "",
                    at: uint(o["at"]) ?? 0, kind: Clip.Kind(rawValue: uint(o["kind"]) ?? 0) ?? .text)
    }

    private static func uint(_ v: Any?) -> UInt64? { (v as? NSNumber)?.uint64Value }
}
