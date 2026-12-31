import AppKit
import PlasmaCore

/// The ⌘T menu: the transforms that fit a clip, each with a glimpse of what it gives.
@MainActor
enum TransformMenu {
    private final class Target: NSObject {
        let onPick: (Transform) -> Void
        let picks: [Transform]
        init(_ picks: [Transform], _ onPick: @escaping (Transform) -> Void) { self.picks = picks; self.onPick = onPick }
        @objc func pick(_ item: NSMenuItem) { onPick(picks[item.tag]) }
    }

    /// The menu for `row`, or nil when nothing fits it (images, files, passwords, or nothing would change).
    static func menu(for row: Row, onPick: @escaping (Transform) -> Void) -> NSMenu? {
        guard row.clip.kind == .text, !row.flags.contains(.secret) else { return nil }
        let offered = Transform.offered(for: Presentation.preview(row.clip), isLink: row.flags.contains(.link))
        guard !offered.isEmpty else { return nil }
        let target = Target(offered.map(\.0), onPick)
        let m = NSMenu(title: "Paste as")
        m.autoenablesItems = false
        m.addItem(withTitle: "Paste as…", action: nil, keyEquivalent: "").isEnabled = false
        for (i, (t, after)) in offered.enumerated() {
            let item = m.addItem(withTitle: t.title, action: #selector(Target.pick), keyEquivalent: "")
            item.target = target
            item.tag = i
            item.representedObject = target  // the menu holds its target while it's up
            if t != .jsonPretty { item.subtitle = Presentation.label(after, max: 48) }
        }
        return m
    }
}
