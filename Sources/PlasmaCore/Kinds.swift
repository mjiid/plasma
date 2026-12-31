/// What kind of text a clip is (link or color), for icons and filters.
public struct ClipFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let link = ClipFlags(rawValue: 1 << 1)
    public static let lines = ClipFlags(rawValue: 1 << 2)
    public static let color = ClipFlags(rawValue: 1 << 4)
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
}
