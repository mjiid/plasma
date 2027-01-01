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
    public static func isColor(_ t: String) -> Bool { color(t) != nil }

    /// Parse the same sRGB values for the filter, list and preview. Each returned channel is 0…1.
    public static func color(_ t: String) -> (red: Double, green: Double, blue: Double, alpha: Double)? {
        if t.hasPrefix("#") {
            guard [4, 7, 9].contains(t.utf8.count) else { return nil }
            let hex = t.dropFirst()
            guard hex.allSatisfy(\.isHexDigit), let value = UInt32(hex, radix: 16) else { return nil }
            func channel(_ shift: Int, _ mask: UInt32 = 255) -> Double { Double((value >> shift) & mask) / Double(mask) }
            switch hex.count {
            case 3: return (channel(8, 15), channel(4, 15), channel(0, 15), 1)
            case 6: return (channel(16), channel(8), channel(0), 1)
            case 8: return (channel(24), channel(16), channel(8), channel(0))
            default: return nil
            }
        }
        let alpha = t.hasPrefix("rgba(")
        guard alpha || t.hasPrefix("rgb("), t.hasSuffix(")"), t.utf8.count < 40 else { return nil }
        let fields = t.dropFirst(alpha ? 5 : 4).dropLast().split(separator: ",", omittingEmptySubsequences: false)
        guard fields.count == (alpha ? 4 : 3) else { return nil }
        var channels = [Double]()
        for (i, field) in fields.enumerated() {
            let component = Text.trimmed(String(field))
            let maxValue: Double = i == 3 ? 1 : 255
            guard component.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }),
                  let value = Double(component), (0...maxValue).contains(value) else { return nil }
            channels.append(value / maxValue)
        }
        return (channels[0], channels[1], channels[2], alpha ? channels[3] : 1)
    }
}
