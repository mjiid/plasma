import AppKit
import PlasmaCore

/// The preview, drawn for what the clip is: files with their icons, a color swatch, a link card,
/// numbered code, or text set for reading.
@MainActor
enum PreviewRenderer {
    private static let mono = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
    private static let caption: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 10, weight: .bold), .kern: 1.2, .foregroundColor: NSColor.secondaryLabelColor,
    ]

    static func render(_ text: String, _ flags: ClipFlags, width: CGFloat) -> NSMutableAttributedString {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if flags.contains(.files) { return files(t) }
        if flags.contains(.color), let color = Style.color(from: t) { return swatch(color, width: width) }
        if flags.contains(.link), let url = URL(string: t), let host = url.host, !host.isEmpty { return link(t, url: url, host: host) }
        if flags.contains(.email) { return email(t) }
        if flags.contains(.code) && flags.contains(.lines) { return numbered(text) }
        let a = NSMutableAttributedString()
        if flags.contains(.code) {
            a.append(text, Style.attrs(.monospacedSystemFont(ofSize: 14, weight: .medium), .labelColor, spacing: 4))
        } else {
            // Short clips are set large, so a one-liner doesn't sit tiny in an empty pane.
            let size: CGFloat = t.count <= 40 ? 24 : t.count <= 140 ? 18 : 14
            a.append(text, Style.attrs(.systemFont(ofSize: size, weight: size > 14 ? .medium : .regular), .labelColor, spacing: size / 3))
        }
        return a
    }

    /// Each file: its icon, its name, and the folder it's in.
    private static func files(_ t: String) -> NSMutableAttributedString {
        let a = NSMutableAttributedString()
        for path in t.split(separator: "\n").prefix(200).map(String.init) {
            let icon = NSTextAttachment()
            icon.image = NSWorkspace.shared.icon(forFile: path)
            icon.bounds = NSRect(x: 0, y: -10, width: 32, height: 32)
            a.append(NSAttributedString(attachment: icon))
            a.append("  \((path as NSString).lastPathComponent)\n", Style.attrs(.systemFont(ofSize: 14, weight: .medium), .labelColor, spacing: 2))
            let there = FileManager.default.fileExists(atPath: path)
            let folder = there ? ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath : "Moved or deleted"
            a.append("\(folder)\n\n", Style.attrs(.systemFont(ofSize: 11.5), .secondaryLabelColor, spacing: 2))
        }
        return a
    }

    private static func swatch(_ color: NSColor, width: CGFloat) -> NSMutableAttributedString {
        let a = NSMutableAttributedString()
        let sw = NSTextAttachment()
        sw.image = Style.swatch(color, NSSize(width: width, height: 150), radius: 14)
        a.append(NSAttributedString(attachment: sw))
        a.append("\n\n", Style.attrs(mono, .labelColor, spacing: 6))
        guard let c = color.usingColorSpace(.sRGB) else { return a }
        let r = Int((c.redComponent * 255).rounded()), g = Int((c.greenComponent * 255).rounded()), b = Int((c.blueComponent * 255).rounded())
        var rows = [("HEX", String(format: "#%02X%02X%02X", r, g, b)), ("RGB", "\(r), \(g), \(b)"),
                    ("HSB", String(format: "%.0f°, %.0f%%, %.0f%%", c.hueComponent * 360, c.saturationComponent * 100, c.brightnessComponent * 100))]
        if c.alphaComponent < 1 { rows.append(("ALPHA", String(format: "%.0f%%", c.alphaComponent * 100))) }
        for (name, value) in rows {
            a.append(name.padding(toLength: 7, withPad: " ", startingAt: 0), caption)
            a.append(value + "\n", Style.attrs(.monospacedSystemFont(ofSize: 15, weight: .medium), .labelColor, spacing: 6))
        }
        return a
    }

    private static func link(_ t: String, url: URL, host: String) -> NSMutableAttributedString {
        let a = NSMutableAttributedString()
        a.append(Style.symbol("globe", 20))
        a.append("  \(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)\n",
                 Style.attrs(.systemFont(ofSize: 24, weight: .bold), .labelColor, spacing: 4))
        if let r = t.range(of: host) {
            let rest = t[r.upperBound...]
            if rest.count > 1 { a.append(rest + "\n", Style.attrs(.systemFont(ofSize: 14), .secondaryLabelColor, spacing: 4)) }
        }
        a.append("\n", Style.attrs(mono, .labelColor, spacing: 4))
        a.append("OPEN LINK\n", caption)
        var linkAttrs = Style.attrs(mono, Style.violet, spacing: 3)
        linkAttrs[.link] = url
        a.append(t, linkAttrs)
        return a
    }

    private static func email(_ t: String) -> NSMutableAttributedString {
        let a = NSMutableAttributedString()
        a.append(Style.symbol("envelope.fill", 18))
        a.append("  \(t)\n", Style.attrs(.systemFont(ofSize: 20, weight: .semibold), .labelColor, spacing: 4))
        a.append("Email address at " + (t.split(separator: "@").last.map(String.init) ?? ""),
                 Style.attrs(.systemFont(ofSize: 13), .secondaryLabelColor, spacing: 4))
        return a
    }

    /// Line numbers in a quiet gutter. ponytail: the numbers are part of the text, so a copy from
    /// the preview includes them; draw them in a ruler if that ever matters.
    private static func numbered(_ text: String) -> NSMutableAttributedString {
        let a = NSMutableAttributedString()
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let gutter = Style.attrs(mono, NSColor.secondaryLabelColor.withAlphaComponent(0.6), spacing: 3)
        let code = Style.attrs(mono, .labelColor, spacing: 3)
        let width = String(lines.count).count
        for (i, line) in lines.prefix(5_000).enumerated() {
            a.append(String(repeating: " ", count: width - String(i + 1).count) + "\(i + 1)  ", gutter)
            a.append(i + 1 < lines.count ? line + "\n" : String(line), code)
        }
        return a
    }

    /// A password or key: nothing of it is drawn until asked.
    static func hidden(clearsAfterUse: Bool) -> NSMutableAttributedString {
        let a = NSMutableAttributedString()
        a.append(Style.symbol("key.fill", 18))
        a.append("  Hidden\n", Style.attrs(.systemFont(ofSize: 20, weight: .semibold), .labelColor, spacing: 4))
        a.append(clearsAfterUse
            ? "This looks like a password or key, so Plasma hides it. ↵ pastes it, then it's cleared from your history.\n\n"
            : "This looks like a password or key, so Plasma hides it. ↵ still pastes it.\n\n",
            Style.attrs(.systemFont(ofSize: 13), .secondaryLabelColor, spacing: 4))
        var show = Style.attrs(.systemFont(ofSize: 13, weight: .medium), Style.violet, spacing: 4)
        show[.link] = NSAttributedString.Key.plasmaReveal
        a.append("Show", show)
        return a
    }

    /// The bold, italics and underlines `rtf` has, laid over `a` when it's the same text.
    static func applyFormatting(of rtf: Data, to a: NSMutableAttributedString) {
        guard let r = NSAttributedString(rtf: rtf, documentAttributes: nil), r.string == a.string else { return }
        let fonts = NSFontManager.shared
        // Regular weight underneath, so the bold words stand out.
        a.enumerateAttribute(.font, in: NSRange(location: 0, length: a.length)) { f, range, _ in
            if let f = f as? NSFont { a.addAttribute(.font, value: NSFont.systemFont(ofSize: f.pointSize, weight: .regular), range: range) }
        }
        r.enumerateAttributes(in: NSRange(location: 0, length: r.length)) { at, range, _ in
            if let font = at[.font] as? NSFont, let f = a.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont {
                let traits = fonts.traits(of: font).intersection([.boldFontMask, .italicFontMask])
                if !traits.isEmpty { a.addAttribute(.font, value: fonts.convert(f, toHaveTrait: traits), range: range) }
            }
            if let u = at[.underlineStyle] { a.addAttribute(.underlineStyle, value: u, range: range) }
        }
    }

    /// Marks every match of `query`, the way Find does; answers the first.
    static func mark(_ query: String, in a: NSMutableAttributedString) -> NSRange? {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return nil }
        let s = a.string as NSString
        var first: NSRange?
        var from = 0
        while from < s.length {
            let r = s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: from, length: s.length - from))
            if r.location == NSNotFound { break }
            first = first ?? r
            a.addAttribute(.backgroundColor, value: NSColor.labelColor.withAlphaComponent(0.16), range: r)
            from = NSMaxRange(r)
        }
        return first
    }
}
