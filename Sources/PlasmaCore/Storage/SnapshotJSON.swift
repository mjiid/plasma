import Foundation

/// Reads and writes history.json's one shape, `{"next_id":…,"clips":[{"id":…,"text":…,…}]}`,
/// straight from and to bytes. Codable spent most of a load in per-field machinery (60% of
/// opening 100,000 clips); this does the same work 5–10 times faster.
///
/// The reader takes only what it expects. Anything else (a negative or fractional number, a lone
/// surrogate, broken syntax) makes it give up, and `HistoryCoding` falls back to Foundation.
enum SnapshotJSON {
    // MARK: writing

    static func write(_ h: History, logPrefix: String? = nil) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(h.clips.reduce(64) { $0 + $1.text.utf8.count + $1.app.utf8.count + 80 })
        out.append(contentsOf: #"{"next_id":"#.utf8)
        number(h.nextId, &out)
        // An optional field older readers skip. It must be replaced atomically with the clips.
        if let logPrefix {
            out.append(contentsOf: #","log_prefix":"#.utf8)
            string(logPrefix, &out)
        }
        out.append(contentsOf: #","clips":["#.utf8)
        for (i, c) in h.clips.enumerated() {
            if i > 0 { out.append(UInt8(ascii: ",")) }
            out.append(contentsOf: #"{"id":"#.utf8); number(c.id, &out)
            out.append(contentsOf: #","text":"#.utf8); string(c.text, &out)
            out.append(contentsOf: #","pinned":"#.utf8); out.append(contentsOf: (c.pinned ? "true" : "false").utf8)
            out.append(contentsOf: #","app":"#.utf8); string(c.app, &out)
            out.append(contentsOf: #","at":"#.utf8); number(c.at, &out)
            out.append(contentsOf: #","kind":"#.utf8); number(c.kind.rawValue, &out)
            out.append(UInt8(ascii: "}"))
        }
        out.append(contentsOf: "]}".utf8)
        return out
    }

    private static func number(_ n: UInt64, _ out: inout [UInt8]) {
        out.append(contentsOf: String(n).utf8)
    }

    private static let hex = Array("0123456789abcdef".utf8)

    private static func string(_ s: String, _ out: inout [UInt8]) {
        out.append(UInt8(ascii: "\""))
        for b in s.utf8 {
            switch b {
            case UInt8(ascii: "\""): out += [92, 34]
            case 92: out += [92, 92]
            case 10: out += [92, UInt8(ascii: "n")]
            case 13: out += [92, UInt8(ascii: "r")]
            case 9: out += [92, UInt8(ascii: "t")]
            case ..<0x20: out += [92, UInt8(ascii: "u"), 48, 48, hex[Int(b >> 4)], hex[Int(b & 15)]]
            default: out.append(b)
            }
        }
        out.append(UInt8(ascii: "\""))
    }

    // MARK: reading

    static func read(_ bytes: UnsafeBufferPointer<UInt8>) -> (clips: [Clip], nextId: UInt64, logPrefix: String?)? {
        var r = Reader(b: bytes)
        var nextId: UInt64 = 1
        var logPrefix: String?
        var clips: [Clip]?
        let ok = r.object { key, r in
            switch key {
            case "next_id": guard let n = r.optionalNumber() else { return false }; nextId = n ?? 1
            case "log_prefix": guard let prefix = r.string() else { return false }; logPrefix = prefix
            case "clips":
                var list: [Clip] = []
                guard r.array({ r in
                    guard let c = r.clip() else { return false }
                    list.append(c)
                    return true
                }) else { return false }
                clips = list
            default: return r.skip()
            }
            return true
        }
        r.spaces()
        guard ok, r.i == bytes.count, let clips else { return nil }
        return (clips, nextId, logPrefix)
    }

    private struct Reader {
        let b: UnsafeBufferPointer<UInt8>
        var i = 0

        mutating func spaces() {
            while i < b.count, b[i] == 32 || b[i] == 10 || b[i] == 13 || b[i] == 9 { i += 1 }
        }

        mutating func eat(_ c: UInt8) -> Bool {
            spaces()
            guard i < b.count, b[i] == c else { return false }
            i += 1
            return true
        }

        /// `{ "key": value, … }`, calling `field` with the reader positioned at each value.
        mutating func object(_ field: (String, inout Reader) -> Bool) -> Bool {
            guard eat(UInt8(ascii: "{")) else { return false }
            if eat(UInt8(ascii: "}")) { return true }
            repeat {
                spaces()
                guard let key = string(), eat(UInt8(ascii: ":")) else { return false }
                spaces()
                guard field(key, &self) else { return false }
            } while eat(UInt8(ascii: ","))
            return eat(UInt8(ascii: "}"))
        }

        mutating func array(_ item: (inout Reader) -> Bool) -> Bool {
            guard eat(UInt8(ascii: "[")) else { return false }
            if eat(UInt8(ascii: "]")) { return true }
            repeat {
                spaces()
                guard item(&self) else { return false }
            } while eat(UInt8(ascii: ","))
            return eat(UInt8(ascii: "]"))
        }

        mutating func clip() -> Clip? {
            var id: UInt64?, text: String?, pinned = false, app = "", at: UInt64 = 0, kind: UInt64 = 0
            let ok = object { key, r in
                switch key {
                case "id": id = r.number()
                case "text": text = r.string()
                case "pinned":
                    guard let p = r.optionalBool() else { return false }
                    pinned = p ?? false
                case "app":
                    if r.null() { return true }
                    guard let a = r.string() else { return false }
                    app = a
                case "at": guard let n = r.optionalNumber() else { return false }; at = n ?? 0
                case "kind": guard let n = r.optionalNumber() else { return false }; kind = n ?? 0
                default: return r.skip()
                }
                return (key != "id" || id != nil) && (key != "text" || text != nil)
            }
            guard ok, let id, let text else { return nil }
            return Clip(id: id, text: text, pinned: pinned, app: app, at: at, kind: Clip.Kind(rawValue: kind) ?? .text)
        }

        mutating func null() -> Bool { literal("null") }

        mutating func literal(_ word: StaticString) -> Bool {
            let n = word.utf8CodeUnitCount
            guard i + n <= b.count, memcmp(b.baseAddress! + i, word.utf8Start, n) == 0 else { return false }
            i += n
            return true
        }

        /// A number, or `.some(nil)` for null; nil when it's neither.
        mutating func optionalNumber() -> UInt64?? { null() ? .some(nil) : number().map { $0 } }
        mutating func optionalBool() -> Bool?? {
            if null() { return .some(nil) }
            if literal("true") { return true }
            if literal("false") { return false }
            return nil
        }

        mutating func number() -> UInt64? {
            let start = i
            var n: UInt64 = 0
            while i < b.count, b[i] >= 48, b[i] <= 57 {
                let (m, o1) = n.multipliedReportingOverflow(by: 10)
                let (s, o2) = m.addingReportingOverflow(UInt64(b[i] - 48))
                guard !o1, !o2 else { return nil }
                n = s
                i += 1
            }
            // A sign, fraction or exponent isn't one of ours: let Foundation decide.
            guard i > start, i == b.count || !(b[i] == UInt8(ascii: ".") || b[i] == UInt8(ascii: "e") || b[i] == UInt8(ascii: "E")) else { return nil }
            return n
        }

        mutating func string() -> String? {
            guard i < b.count, b[i] == UInt8(ascii: "\"") else { return nil }
            i += 1
            let start = i
            while i < b.count, b[i] != UInt8(ascii: "\""), b[i] != 92 {
                if b[i] < 0x20 { return nil }
                i += 1
            }
            guard i < b.count else { return nil }
            if b[i] == UInt8(ascii: "\"") {
                defer { i += 1 }
                return String(validating: UnsafeBufferPointer(rebasing: b[start..<i]), as: UTF8.self)
            }
            // Escapes: copy what's been read so far, then decode the rest byte by byte.
            var out = Array(b[start..<i])
            while i < b.count {
                let c = b[i]
                i += 1
                if c == UInt8(ascii: "\"") { return String(validating: out, as: UTF8.self) }
                if c < 0x20 { return nil }
                guard c == 92 else { out.append(c); continue }
                guard i < b.count else { return nil }
                let e = b[i]
                i += 1
                switch e {
                case UInt8(ascii: "\""), 92, UInt8(ascii: "/"): out.append(e)
                case UInt8(ascii: "n"): out.append(10)
                case UInt8(ascii: "r"): out.append(13)
                case UInt8(ascii: "t"): out.append(9)
                case UInt8(ascii: "b"): out.append(8)
                case UInt8(ascii: "f"): out.append(12)
                case UInt8(ascii: "u"):
                    guard var u = hex4() else { return nil }
                    if (0xD800..<0xDC00).contains(u) {
                        guard literal("\\u"), let low = hex4(), (0xDC00..<0xE000).contains(low) else { return nil }
                        u = 0x10000 + ((u - 0xD800) << 10) + (low - 0xDC00)
                    }
                    guard let scalar = Unicode.Scalar(u) else { return nil }
                    out += Array(String(Character(scalar)).utf8)
                default: return nil
                }
            }
            return nil
        }

        mutating func hex4() -> UInt32? {
            guard i + 4 <= b.count else { return nil }
            var v: UInt32 = 0
            for _ in 0..<4 {
                let c = b[i]
                i += 1
                switch c {
                case 48...57: v = v << 4 | UInt32(c - 48)
                case 97...102: v = v << 4 | UInt32(c - 87)
                case 65...70: v = v << 4 | UInt32(c - 55)
                default: return nil
                }
            }
            return v
        }

        /// Steps over a value this reader doesn't use.
        mutating func skip() -> Bool {
            spaces()
            guard i < b.count else { return false }
            switch b[i] {
            case UInt8(ascii: "\""): return string() != nil
            case UInt8(ascii: "{"): return object { _, r in r.skip() }
            case UInt8(ascii: "["): return array { r in r.skip() }
            case UInt8(ascii: "t"): return literal("true")
            case UInt8(ascii: "f"): return literal("false")
            case UInt8(ascii: "n"): return null()
            default:
                let start = i
                while i < b.count, b[i] == UInt8(ascii: "-") || b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: ".")
                    || b[i] == UInt8(ascii: "e") || b[i] == UInt8(ascii: "E") || (48...57).contains(b[i]) { i += 1 }
                return i > start
            }
        }
    }
}
