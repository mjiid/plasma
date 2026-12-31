/// What kind of text a clip is (link, color, code, email), for icons and filters.
public struct ClipFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let link = ClipFlags(rawValue: 1 << 1)
    public static let lines = ClipFlags(rawValue: 1 << 2)
    public static let code = ClipFlags(rawValue: 1 << 3)
    public static let color = ClipFlags(rawValue: 1 << 4)
    public static let email = ClipFlags(rawValue: 1 << 5)
    public static let image = ClipFlags(rawValue: 1 << 6)
    public static let files = ClipFlags(rawValue: 1 << 7)

    public init(_ clip: Clip) {
        switch clip.kind {
        case .image: self = .image
        case .files: self = .files
        case .text:
            let t = Text.trimmed(clip.text)
            var f: ClipFlags = []
            if t.hasPrefix("http://") || t.hasPrefix("https://") { f.insert(.link) }
            if t.utf8.contains(10) { f.insert(.lines) }
            if Kinds.isColor(t) { f.insert(.color) }
            if Kinds.isEmail(t) { f.insert(.email) }
            if Kinds.isCode(t) { f.insert(.code) }
            self = f
        }
    }
}

public enum Kinds {
    /// `#RGB`, `#RRGGBB`, `#RRGGBBAA` or `rgb(...)`; the popup shows plain text if it doesn't parse.
    public static func isColor(_ t: String) -> Bool {
        let n = t.utf8.count
        return (t.hasPrefix("#") && [4, 7, 9].contains(n) && !Text.has(t, " "))
            || ((t.hasPrefix("rgb(") || t.hasPrefix("rgba(")) && t.hasSuffix(")") && n < 40)
    }

    /// One token with an `@` and a dot, not a link. A heuristic, not RFC 5322.
    public static func isEmail(_ t: String) -> Bool {
        Text.has(t, "@") && Text.has(t, ".") && !Text.has(t, " ") && !Text.has(t, "\n") && !Text.has(t, "://") && t.utf8.count < 255
    }

    /// One-line JSON, multi-line text with code punctuation, or a line starting with a shell command.
    public static func isCode(_ t: String) -> Bool {
        if ((t.hasPrefix("{") && t.hasSuffix("}")) || (t.hasPrefix("[") && t.hasSuffix("]"))) && Text.has(t, "\"") && Text.has(t, ":") {
            return true
        }
        if Text.has(t, "\n") {
            return ["{", "};", "=>", "def ", "fn ", "func ", "import ", "</", "#include"].contains { Text.has(t, $0) }
        }
        return ["git ", "npm ", "brew ", "cd ", "ls ", "curl ", "docker ", "python", "sudo ", "$ ", "ssh "].contains(where: t.hasPrefix)
    }
}
