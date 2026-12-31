import AppKit

/// The few view and text styles the popup and Settings share.
@MainActor
enum Style {
    /// The one accent, used sparingly (links, the Allow button): Plasma's violet, from the app icon.
    static let violet = NSColor(srgbRed: 0.545, green: 0.361, blue: 0.965, alpha: 1)

    static func label(_ s: String, _ size: CGFloat, _ color: NSColor = .labelColor, weight: NSFont.Weight = .regular) -> NSTextField {
        let t = NSTextField(labelWithString: s)
        t.maximumNumberOfLines = 1
        t.cell?.wraps = false
        t.cell?.truncatesLastVisibleLine = true
        t.lineBreakMode = .byTruncatingTail
        t.font = .systemFont(ofSize: size, weight: weight)
        t.textColor = color
        return t
    }

    static func hairline(_ frame: NSRect) -> NSView {
        let b = NSBox(frame: frame)
        b.boxType = .custom
        b.borderWidth = 0
        b.fillColor = NSColor.separatorColor.withAlphaComponent(0.6)
        return b
    }

    static func swatch(_ color: NSColor, _ size: NSSize, radius: CGFloat) -> NSImage {
        NSImage(size: size, flipped: false) { r in
            let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
            color.setFill()
            p.fill()
            NSColor(white: 0.5, alpha: 0.35).setStroke()
            p.stroke()
            return true
        }
    }

    /// A key cap such as ⌘P drawn as a small chip, then what it does. Answers the label and the next x.
    static func hint(in view: NSView, x: CGFloat, key: String, does: String) -> (NSTextField, CGFloat) {
        let k = label(key, 11, .secondaryLabelColor, weight: .medium)
        k.alignment = .center
        k.sizeToFit()
        let kw = max(k.frame.width + 10, 20)
        let chip = NSBox(frame: NSRect(x: x, y: 11, width: kw, height: 18))
        chip.boxType = .custom
        chip.borderWidth = 0
        chip.cornerRadius = 5
        chip.fillColor = NSColor.labelColor.withAlphaComponent(0.08)
        chip.contentViewMargins = .zero
        k.frame = NSRect(x: 0, y: 1, width: kw, height: 15)
        chip.contentView?.addSubview(k)
        let w = label(does, 11.5, .secondaryLabelColor)
        w.sizeToFit()
        w.frame = NSRect(x: x + kw + 6, y: 12, width: w.frame.width + 4, height: 16)
        view.addSubview(chip)
        view.addSubview(w)
        return (w, w.frame.maxX + 14)
    }

    static func attrs(_ font: NSFont, _ color: NSColor, spacing: CGFloat) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = spacing
        p.paragraphSpacing = spacing * 1.6
        return [.font: font, .foregroundColor: color, .paragraphStyle: p]
    }

    /// A small caps label, such as a section header.
    static func caps(_ s: String, size: CGFloat = 10, color: NSColor = .tertiaryLabelColor) -> NSAttributedString {
        NSAttributedString(string: s.uppercased(), attributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold), .kern: 1.2, .foregroundColor: color])
    }

    static func symbol(_ name: String, _ size: CGFloat) -> NSAttributedString {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
            .applying(.init(paletteColors: [.secondaryLabelColor]))
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return .init() }
        let a = NSTextAttachment()
        a.image = img
        a.bounds = NSRect(x: 0, y: -size * 0.18, width: img.size.width, height: img.size.height)
        return NSAttributedString(attachment: a)
    }

    /// `#RGB`, `#RRGGBB`, `#RRGGBBAA` or `rgb(a)(r, g, b[, a])`.
    static func color(from text: String) -> NSColor? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("#") {
            let hex = t.dropFirst()
            guard let v = UInt64(hex, radix: 16) else { return nil }
            func c(_ shift: UInt64, _ mask: UInt64) -> CGFloat { CGFloat((v >> shift) & mask) / CGFloat(mask) }
            switch hex.count {
            case 3: return NSColor(srgbRed: c(8, 15), green: c(4, 15), blue: c(0, 15), alpha: 1)
            case 6: return NSColor(srgbRed: c(16, 255), green: c(8, 255), blue: c(0, 255), alpha: 1)
            case 8: return NSColor(srgbRed: c(24, 255), green: c(16, 255), blue: c(8, 255), alpha: c(0, 255))
            default: return nil
            }
        }
        guard t.hasPrefix("rgb") else { return nil }
        let n = t.split { !"0123456789.".contains($0) }.compactMap { Double($0) }
        guard n.count >= 3, n[..<3].allSatisfy({ $0 <= 255 }) else { return nil }
        return NSColor(srgbRed: n[0] / 255, green: n[1] / 255, blue: n[2] / 255, alpha: n.count > 3 ? min(n[3], 1) : 1)
    }

    private static var appNames: [String: String] = [:]

    /// The app's name, read from disk once per app (the list asks on every keystroke).
    static func appName(_ path: String) -> String {
        guard !path.isEmpty else { return "" }
        if let n = appNames[path] { return n }
        let name = loadName(path)
        appNames[path] = name
        return name
    }

    private static var fileIcons: [String: NSImage] = [:]

    /// An app's (or any file's) icon, drawn once into a small bitmap. Workspace icons are drawn
    /// lazily, and an image view redraws one each time it's given it.
    static func appIcon(_ path: String) -> NSImage? {
        guard !path.isEmpty else { return nil }
        if let i = fileIcons[path] { return i }
        let i = loadIcon(path).map(iconImage) ?? NSWorkspace.shared.icon(forFile: path)
        // ponytail: copied files are many; start over past 256 icons (16 KB each) rather than track use.
        if fileIcons.count >= 256 { fileIcons.removeAll() }
        fileIcons[path] = i
        return i
    }

    /// Looks up the icons and names of `apps` off the main thread, so none costs the popup its
    /// first-time lookup (10–30 ms for an icon).
    static func prewarm(apps: [String]) {
        let paths = apps.filter { !$0.isEmpty && fileIcons[$0] == nil }
        DispatchQueue.global(qos: .utility).async {
            let loaded = paths.map { (path: $0, name: loadName($0), icon: loadIcon($0)) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    for l in loaded {
                        appNames[l.path] = l.name
                        if fileIcons[l.path] == nil, let icon = l.icon { fileIcons[l.path] = iconImage(icon) }
                    }
                }
            }
        }
    }

    private nonisolated static func loadName(_ path: String) -> String {
        let n = FileManager.default.displayName(atPath: path)
        return n.hasSuffix(".app") ? String(n.dropLast(4)) : n
    }

    private nonisolated static func loadIcon(_ path: String) -> CGImage? {
        let icon = NSWorkspace.shared.icon(forFile: (path as NSString).resolvingSymlinksInPath)
        var rect = NSRect(x: 0, y: 0, width: 64, height: 64)
        return icon.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    private static func iconImage(_ cg: CGImage) -> NSImage { NSImage(cgImage: cg, size: NSSize(width: 32, height: 32)) }

    private static var symbols: [String: NSImage] = [:]

    /// An SF Symbol, looked up once.
    static func symbolImage(_ name: String) -> NSImage? {
        if let i = symbols[name] { return i }
        let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        symbols[name] = i
        return i
    }
}

extension NSAttributedString.Key {
    static let plasmaReveal = URL(string: "plasma:reveal")!
}

extension NSMutableAttributedString {
    func append(_ s: String, _ attrs: [NSAttributedString.Key: Any]) { append(NSAttributedString(string: s, attributes: attrs)) }
}
