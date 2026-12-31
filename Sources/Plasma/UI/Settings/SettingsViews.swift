import AppKit

/// Lays out top-down, the way the page reads.
class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// The soft rounded card a section's rows sit on.
final class Card: FlippedView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        layer?.backgroundColor = NSColor(white: 1, alpha: dark ? 0.05 : 0.55).cgColor
        layer?.borderColor = NSColor(white: dark ? 1 : 0, alpha: dark ? 0.08 : 0.07).cgColor
    }
}

/// A setting: its name and a line on what it does, with its controls on the right.
final class SettingRow: FlippedView {
    init(title: String, detail: String, controls: [NSView]) {
        let width = SettingsWindow.cardWidth
        var x = width - 16
        for c in controls.reversed() {
            c.frame.origin.x = x - c.frame.width
            x = c.frame.minX - 12
        }
        let textWidth = x - 16 - 8
        let name = Style.label(title, 13, weight: .medium)
        let note = Style.label(detail, 11.5, .secondaryLabelColor)
        note.maximumNumberOfLines = 0
        note.cell?.wraps = true
        note.preferredMaxLayoutWidth = textWidth
        let noteHeight = detail.isEmpty ? 0 : note.fittingSize.height
        let height = max(44, 12 + 17 + (detail.isEmpty ? 0 : 2 + noteHeight) + 12)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        name.frame = NSRect(x: 16, y: 12, width: textWidth, height: 17)
        note.frame = NSRect(x: 16, y: 31, width: textWidth, height: noteHeight)
        addSubview(name)
        if !detail.isEmpty { addSubview(note) }
        for c in controls {
            c.frame.origin.y = ((height - c.frame.height) / 2).rounded()
            addSubview(c)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

/// An ignored app: its icon and name, and a button to take it off the list.
final class AppRow: FlippedView {
    init(path: String, remove: NSButton) {
        let width = SettingsWindow.cardWidth
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 38))
        let icon = NSImageView(image: Style.appIcon(path) ?? NSImage())
        icon.frame = NSRect(x: 16, y: 8, width: 22, height: 22)
        let name = Style.label(Style.appName(path), 13)
        name.frame = NSRect(x: 48, y: 10, width: width - 100, height: 18)
        remove.frame.origin = NSPoint(x: width - 16 - remove.frame.width, y: 9)
        for v in [icon, name, remove] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

/// The shortcut, drawn as a key cap like the popup's hints; click it to record another.
final class KeyChip: NSButton {
    init(_ title: String, accent: Bool, _ target: AnyObject, _ action: Selector) {
        super.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 6
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: accent ? Style.violet : NSColor.labelColor,
        ])
        sizeToFit()
        frame.size = NSSize(width: frame.width + 20, height: 24)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor }
}
