import Foundation

/// ⌘T: the selected text pasted changed. The result is pasted and saved as a clip of its own.
public enum Transform: CaseIterable, Sendable {
    case trim, upper, lower, title, jsonPretty, jsonCompact, urlDecode, urlEncode, untrack, base64Decode, base64Encode

    public var title: String {
        switch self {
        case .trim: "Trimmed"
        case .upper: "UPPERCASE"
        case .lower: "lowercase"
        case .title: "Title Case"
        case .jsonPretty: "Tidy JSON"
        case .jsonCompact: "JSON on one line"
        case .urlDecode: "URL-decoded"
        case .urlEncode: "URL-encoded"
        case .untrack: "Link without tracking"
        case .base64Decode: "Base64-decoded"
        case .base64Encode: "Base64-encoded"
        }
    }

    /// `s` changed, or nil if this transform doesn't apply to it.
    public func apply(_ s: String) -> String? {
        switch self {
        case .trim:
            var lines: [String] = []
            for l in s.components(separatedBy: "\n") {
                let t = l.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty || !(lines.last?.isEmpty ?? true) { lines.append(t) }
            }
            return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        case .upper: return s.localizedUppercase
        case .lower: return s.localizedLowercase
        case .title: return s.localizedCapitalized
        case .jsonPretty: return Transform.respacedJSON(s, pretty: true)
        case .jsonCompact: return Transform.respacedJSON(s, pretty: false)
        case .urlDecode: return s.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
        case .urlEncode:
            var ok = CharacterSet.alphanumerics
            ok.insert(charactersIn: "-._~")
            return s.addingPercentEncoding(withAllowedCharacters: ok)
        case .untrack:
            guard var u = URLComponents(string: s.trimmingCharacters(in: .whitespacesAndNewlines)), u.host != nil else { return nil }
            let kept = (u.queryItems ?? []).filter { !Transform.isTracking($0.name) }
            u.queryItems = kept.isEmpty ? nil : kept
            return u.string
        case .base64Decode:
            var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while t.utf8.count % 4 != 0 { t += "=" }
            return Data(base64Encoded: t).flatMap { String(data: $0, encoding: .utf8) }
        case .base64Encode: return Data(s.utf8).base64EncodedString()
        }
    }

    /// The transforms worth offering for `s`: only those that fit it and would change it.
    public static func offered(for s: String, isLink: Bool) -> [(Transform, String)] {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = isLink || t.hasPrefix("http")
        let json = (t.hasPrefix("{") || t.hasPrefix("[")) && respacedJSON(t, pretty: false) != nil
        var picks: [Transform] = []
        if link { picks.append(.untrack) }
        if json { picks += [.jsonPretty, .jsonCompact] }
        picks.append(.trim)
        if !link && !json { picks += [.upper, .lower, .title] }
        if t.range(of: "%[0-9A-Fa-f]{2}", options: .regularExpression) != nil { picks.append(.urlDecode) }
        if !link && !json { picks.append(.urlEncode) }
        if t.utf8.count >= 8 && t.range(of: "^[A-Za-z0-9+/_=-]+$", options: .regularExpression) != nil { picks.append(.base64Decode) }
        if !link && t.utf8.count < 2_000 { picks.append(.base64Encode) }
        return picks.compactMap { tr in
            guard let after = tr.apply(t), !after.isEmpty, after != t else { return nil }
            return (tr, after)
        }
    }

    static let trackingParams: Set<String> = ["fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid",
                                              "igshid", "mc_cid", "mc_eid", "_hsenc", "_hsmi", "ref_src", "si", "spm",
                                              "oly_enc_id", "vero_id"]

    static func isTracking(_ name: String) -> Bool { name.hasPrefix("utm_") || trackingParams.contains(name) }

    /// JSON re-spaced with its keys kept in their order (a parse-and-print would sort them),
    /// or nil unless it parses.
    static func respacedJSON(_ s: String, pretty: Bool) -> String? {
        guard (try? JSONSerialization.jsonObject(with: Data(s.utf8), options: .fragmentsAllowed)) != nil else { return nil }
        var out = ""
        var depth = 0
        var inString = false, escaped = false
        let chars = Array(s)
        func newline() { out += "\n" + String(repeating: "  ", count: depth) }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            defer { i += 1 }
            if inString {
                out.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                continue
            }
            switch c {
            case " ", "\n", "\r", "\t", "\r\n": continue
            case "\"": inString = true; out.append(c)
            case "{", "[":
                // An empty object or array stays on one line.
                let close: Character = c == "{" ? "}" : "]"
                var j = i + 1
                while j < chars.count && chars[j].isWhitespace { j += 1 }
                if j < chars.count && chars[j] == close { out += "\(c)\(close)"; i = j; continue }
                out.append(c); depth += 1
                if pretty { newline() }
            case "}", "]":
                depth -= 1
                if pretty { newline() }
                out.append(c)
            case ",":
                out.append(c)
                if pretty { newline() }
            case ":": out += pretty ? ": " : ":"
            default: out.append(c)
            }
        }
        return out
    }
}
