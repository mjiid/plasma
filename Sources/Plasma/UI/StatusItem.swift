import AppKit
import PlasmaCore

@MainActor
protocol StatusItemDelegate: AnyObject {
    func statusItemToggled()
    /// The latest clips, for the right-click menu.
    func statusItemRecent() -> [Row]
    func statusItemChose(_ id: UInt64)
    func statusItemOpenSettings()
    func statusItemClearHistory()
}

/// The menu-bar icon: a click opens the popup; a right-click lists the latest clips and the app's commands.
@MainActor
final class StatusItem: NSObject {
    private static let menuRows = 10
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private weak var delegate: StatusItemDelegate?
    private let attachments: Attachments?
    var shortcutLabel = Shortcut.standard.label {
        didSet { item.button?.toolTip = "Plasma clipboard  \(shortcutLabel)" }
    }

    init(delegate: StatusItemDelegate, attachments: Attachments?) {
        self.delegate = delegate
        self.attachments = attachments
        super.init()
        guard let button = item.button else { return }
        button.image = Self.mark
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = "Plasma clipboard  \(shortcutLabel)"
    }

    /// The icon's "p." drawn as a template, so it follows the menu bar's color.
    private static let mark: NSImage = {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let base = NSFont.systemFont(ofSize: 17, weight: .semibold)
            let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 17) } ?? base
            ("p" as NSString).draw(at: NSPoint(x: 2, y: -1), withAttributes: [.font: font, .foregroundColor: NSColor.black])
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: 13, y: 3, width: 3.2, height: 3.2)).fill()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Plasma"
        return img
    }()

    @objc private func clicked() {
        guard let e = NSApp.currentEvent, e.type == .rightMouseUp || e.modifierFlags.contains(.control) else {
            delegate?.statusItemToggled()
            return
        }
        Paster.rememberFrontApp()
        item.menu = menu()
        item.button?.performClick(nil)
        item.menu = nil
    }

    private func menu() -> NSMenu {
        let m = NSMenu()
        let recent = delegate?.statusItemRecent().prefix(Self.menuRows) ?? []
        for r in recent {
            let it = m.addItem(withTitle: Presentation.label(Presentation.title(r.clip, r.flags), max: 48),
                               action: #selector(recentPicked), keyEquivalent: "")
            it.target = self
            it.representedObject = r.clip.id
            let icon = r.clip.kind == .image ? attachments?.thumbnail(named: r.clip.imageName)
                : r.clip.kind == .files ? NSWorkspace.shared.icon(forFile: Presentation.firstLine(r.clip.text))
                : Style.appIcon(r.clip.app)
            if let icon = icon?.copy() as? NSImage {
                icon.size = NSSize(width: 16, height: 16)
                it.image = icon
            }
        }
        if !recent.isEmpty { m.addItem(.separator()) }
        add(to: m, "Open Plasma  \(shortcutLabel)", #selector(open))
        add(to: m, "Settings…", #selector(settings))
        add(to: m, "Clear History (keeps pins)", #selector(clear))
        m.addItem(.separator())
        add(to: m, "Quit Plasma", #selector(quit))
        return m
    }

    private func add(to m: NSMenu, _ title: String, _ action: Selector) {
        m.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
    }

    @objc private func recentPicked(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UInt64 { delegate?.statusItemChose(id) }
    }
    @objc private func open() { delegate?.statusItemToggled() }
    @objc private func settings() { delegate?.statusItemOpenSettings() }
    @objc private func clear() { delegate?.statusItemClearHistory() }
    @objc private func quit() { NSApp.terminate(nil) }
}
