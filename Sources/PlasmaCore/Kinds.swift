/// What kind of text a clip is (link, color, code, email, password or key), for icons and filters.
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
    public static let secret = ClipFlags(rawValue: 1 << 8)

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
            if Kinds.isSecret(t) { f.insert(.secret) }
            self = f
        }
    }
}

public enum Kinds {
    /// Prefixes of well-known API keys and tokens.
    static let keyPrefixes = ["sk-", "sk_live_", "sk_test_", "rk_live_", "ghp_", "gho_", "ghu_", "ghs_", "github_pat_",
                              "glpat-", "xoxb-", "xoxp-", "xapp-", "AKIA", "ASIA", "AIza", "ya29.", "npm_", "pypi-",
                              "shpat_", "hf_", "SG.", "dop_v1_"]

    /// Whether `t` (trimmed) looks like a password, API key, token or private key, so it's hidden.
    /// A heuristic: a password with no digit or symbol slips through; a long mixed-case
    /// identifier can be hidden by mistake (it's one click to show).
    public static func isSecret(_ t: String) -> Bool {
        if t.hasPrefix("-----BEGIN") && Text.has(t, "PRIVATE KEY") { return true }
        if isLabelledPassword(t) { return true }
        let b = t.utf8
        let n = b.count
        if n < 10 || n > 512 || b.contains(32) || b.contains(10) || Text.has(t, "://") || isEmail(t) { return false }
        if n >= 16 && keyPrefixes.contains(where: t.hasPrefix) { return true }
        // A JWT: three base64 parts.
        if t.hasPrefix("eyJ") && b.filter({ $0 == UInt8(ascii: ".") }).count == 2 && n >= 30 { return true }
        // Code and data, not a password: compact JSON, markup, calls, paths.
        if b.contains(UInt8(ascii: "\"")) || t.hasPrefix("{") || t.hasPrefix("[") || t.hasPrefix("<")
            || (b.contains(UInt8(ascii: "(")) && b.contains(UInt8(ascii: ")")))
            || b.filter({ $0 == UInt8(ascii: "/") }).count >= 2 { return false }
        var lower = false, upper = false, digit = false, symbol = false
        for c in b {
            switch c {
            case 97...122: lower = true
            case 65...90: upper = true
            case 48...57: digit = true
            default: symbol = true
            }
        }
        return (lower && upper && digit && symbol) || (n >= 24 && lower && upper && digit)
    }

    /// One short line like "Wi-Fi password: Sunrise-Garden-2026" or "PIN = 4821".
    static func isLabelledPassword(_ t: String) -> Bool {
        let b = Array(t.utf8)
        if b.count > 200 || b.contains(10) || Text.has(t, "://") { return false }
        for word in ["password", "passwd", "passcode", "pwd", "pin", "mot de passe"] {
            guard let i = Text.firstIndex(of: Array(word.utf8), in: b, from: 0) else { continue }
            // A whole word: "spinner: 3" isn't a PIN.
            if i > 0 && Text.isASCIILetter(b[i - 1]) { continue }
            var j = i + word.utf8.count
            while j < b.count && (b[j] == 32 || b[j] == 9) { j += 1 }
            guard j < b.count, b[j] == UInt8(ascii: ":") || b[j] == UInt8(ascii: "=") else { continue }
            var k = j + 1
            while k < b.count && (b[k] == 32 || b[k] == 9) { k += 1 }
            if b.count - k >= 4 { return true }
        }
        return false
    }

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
