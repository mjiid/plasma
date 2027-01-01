import AppKit
import Carbon.HIToolbox
import PlasmaCore
import Quartz

/// A clip as the popup shows it.
struct Row {
    let clip: Clip
    let flags: ClipFlags
}

enum PasteMode {
    case paste
    /// ⇧↵: onto the clipboard only.
    case copyOnly
    /// ⌥↵: without the formatting it was copied with.
    case plain
}

/// What the user does in the popup. The popup only shows clips and reports intents; the
/// controller behind it decides what they do to the history.
@MainActor
protocol PopupDelegate: AnyObject {
    func popupOpened()
    func popupQueryChanged(_ query: String)
    func popupChose(_ ids: [UInt64], mode: PasteMode)
    func popupTogglePin(_ id: UInt64)
    func popupDelete(_ id: UInt64)
    /// Brings back the last deleted clip; false if there's none to bring back.
    func popupUndoDelete() -> Bool
    func popupTransform(_ id: UInt64, _ transform: Transform)
    func popupOpenSettings()
}

/// The search popup over any app: search field, clip list, preview, and the shortcut bar.
@MainActor
final class PopupController: NSObject {
    static let width: CGFloat = 720, height: CGFloat = 460
    static let head: CGFloat = 56, foot: CGFloat = 40, listWidth: CGFloat = 300

    weak var delegate: PopupDelegate?
    let attachments: Attachments?
    var shortcutLabel = Shortcut.standard.label

    // Views, built once.
    let panel: PopupPanel
    let field = NSTextField()
    let count = Style.label("", 12, .tertiaryLabelColor)
    let table = NSTableView()
    let listScroll = NSScrollView()
    let previewScroll = NSScrollView()
    let preview = NSTextView()
    let meta = Style.label("", 11.5, .tertiaryLabelColor)
    let notice = Style.label("", 11.5, .secondaryLabelColor)
    let sourceBar = SourceBar()
    let empty = NSView()
    let emptyHint = Style.label("", 12.5, .secondaryLabelColor)
    let noMatch = Style.label("", 13, .secondaryLabelColor)
    let divider = Style.hairline(.zero)
    let allow = NSButton(title: "Allow auto-paste", target: nil, action: nil)
    let allowFirstRun = NSButton(title: "Enable auto-paste", target: nil, action: nil)
    var enterHint = NSTextField()

    // What the list shows.
    var rows: [Row] = []
    var items: [ListItem] = []
    /// Cells of rows the list let go: `reloadData` asks for new cells before handing back the old
    /// ones, so its own reuse never kicks in while typing.
    var spareCells: [ClipCell] = []
    var selectionAnchor = -1, selectionLead = -1, extendingSelection = false
    /// The current Quick Look files, until the selection moves or the viewer closes.
    var quickLookItems: [URL] = []

    private(set) var isOpen = false
    /// A message said while closed, shown at the next open.
    private var held: String?
    private var hiddenAt: CFAbsoluteTime = 0

    init(attachments: Attachments?) {
        self.attachments = attachments
        panel = PopupPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.height),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        build()
        panel.onQuickLookEnd = { [weak self] in self?.releaseQuickLook() }
    }

    // MARK: showing and hiding

    /// Centered on the screen the pointer is on, with a quick fade and lift in.
    func show() {
        Paster.rememberFrontApp()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let vis = screen?.visibleFrame else { return }
        let at = NSPoint(x: (vis.midX - Self.width / 2).rounded(), y: (vis.midY - Self.height / 2).rounded())
        let canPaste = Paster.canPaste
        enterHint.stringValue = canPaste ? "Paste" : "Copy"
        allow.isHidden = canPaste
        allowFirstRun.isHidden = canPaste
        emptyHint.stringValue = shortcutLabel.isEmpty
            ? "Copy anything, then click the menu bar icon to find it again."
            : "Copy anything, then press \(shortcutLabel) to find it again."
        notice.stringValue = ""
        field.stringValue = ""
        isOpen = true
        delegate?.popupOpened()
        if let h = held { held = nil; say(h) }
        panel.setFrameOrigin(NSPoint(x: at.x, y: at.y - 8))
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            // The frame animates; setFrameOrigin through the animator doesn't move the window.
            panel.animator().setFrame(NSRect(origin: at, size: panel.frame.size), display: true)
        }, completionHandler: { [self] in MainActor.assumeIsolated { if isOpen { panel.setFrameOrigin(at) } } })
        if let path = TestEnvironment.value("PLASMA_SNAPSHOT") { snapshot(to: path) }
    }

    /// For the UI tests: the popup as a PNG, without needing screen recording.
    private func snapshot(to path: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [self] in
            guard let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }

    func hide() {
        guard isOpen else { return }
        isOpen = false
        hiddenAt = CFAbsoluteTimeGetCurrent()
        panel.orderOut(nil)
        closeQuickLook()
        if !field.stringValue.isEmpty {
            field.stringValue = ""
            delegate?.popupQueryChanged("")
        }
    }

    func toggle() {
        if isOpen { return hide() }
        // A click on the menu-bar icon first closes the popup (it loses focus); don't reopen it at once.
        if CFAbsoluteTimeGetCurrent() - hiddenAt < 0.3 { return }
        show()
    }

    /// Draws the popup once, invisibly, shortly after launch, so the first ⇧⌘V opens it as fast as
    /// every later one. Costs the few MB it takes after its first use anyway.
    func prewarm() {
        guard !isOpen, let vis = NSScreen.main?.visibleFrame else { return }
        _ = Paster.canPaste  // the first answer takes ~20 ms; later ones are cached
        SourceBar.prewarm()
        // Fill the list and preview for real (unseen), so the first open finds rows, fonts and
        // icons ready: without this it took ~50 ms instead of ~20.
        isOpen = true
        delegate?.popupOpened()
        isOpen = false
        panel.setFrameOrigin(NSPoint(x: vis.midX - Self.width / 2, y: vis.midY))
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in
            if !isOpen { panel.orderOut(nil) }
            panel.ignoresMouseEvents = false
        }
    }

    /// A short message in the footer, gone after five seconds.
    func say(_ text: String) {
        guard isOpen else { held = text; return }
        // "Allow auto-paste" steps aside meanwhile, so the message isn't cut off.
        notice.stringValue = text
        allow.isHidden = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [self] in
            guard notice.stringValue == text else { return }
            notice.stringValue = ""
            allow.isHidden = Paster.canPaste
        }
    }

    func accessGranted() {
        allow.isHidden = true
        allowFirstRun.isHidden = true
        enterHint.stringValue = "Paste"
        say("Auto-paste is on: ↵ pastes into the app you were in")
    }

    // MARK: keys

    /// ⌘-shortcuts. There's no Edit menu in a menu-bar app, so the field's are routed by hand.
    func handleCommandKey(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard mods.contains(.command) else { return false }
        if e.keyCode == UInt16(kVK_Delete) {
            if let id = selectedId { delegate?.popupDelete(id) }
            return true
        }
        let c = e.charactersIgnoringModifiers?.lowercased().first ?? " "
        if let n = c.wholeNumberValue, n >= 1 {
            if n <= rows.count { choose([rows[n - 1].clip.id]) }
            return true
        }
        switch c {
        case "z" where !mods.contains(.shift):
            // ⌘Z brings back the last deleted clip; with none to bring back, it undoes typing.
            if delegate?.popupUndoDelete() == true { return true }
            return NSApp.sendAction(Selector(("undo:")), to: nil, from: self)
        case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
        case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
        case "x": return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
        case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
        case "p": if let id = selectedId { delegate?.popupTogglePin(id) }
        case "y": toggleQuickLook()
        case "t": showTransformMenu()
        case "o": openSelected()
        case ",": openSettings()
        case "w": hide()
        case "q": NSApp.terminate(nil)
        default: return false
        }
        return true
    }

    func choose(_ ids: [UInt64]) {
        guard !ids.isEmpty else { return }
        let m = NSApp.currentEvent?.modifierFlags ?? []
        let mode: PasteMode = m.contains(.shift) ? .copyOnly : m.contains(.option) ? .plain : .paste
        hide()
        delegate?.popupChose(ids, mode: mode)
    }

    @objc func openSettings() {
        hide()
        delegate?.popupOpenSettings()
    }

    @objc func allowClicked() {
        Paster.askForAccess(granted: { [weak self] in self?.accessGranted() },
                            stale: { [weak self] in self?.say("Plasma already switched on there? Remove it with −, then add it again") })
    }

    // MARK: Quick Look, Open, ⌘T

    /// Quick Look accepts local files. Open also accepts web links.
    func urls(of row: Row, forQuickLook: Bool) -> [URL] {
        switch row.clip.kind {
        case .image: return attachments?.plainCopy(ofImage: row.clip.imageName, forQuickLook: forQuickLook).map { [$0] } ?? []
        case .files:
            return Pasteboard.filePaths(in: row.clip.text)
                .filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
        case .text:
            let t = row.clip.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return !forQuickLook && row.flags.contains(.link) ? URL(string: t).map { [$0] } ?? [] : []
        }
    }

    private func releaseQuickLook() {
        quickLookItems = []
        attachments?.endQuickLook()
    }

    func closeQuickLook() {
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible { QLPreviewPanel.shared().orderOut(nil) }
        releaseQuickLook()
    }

    func toggleQuickLook() {
        guard let q = QLPreviewPanel.shared() else { return }
        if q.isVisible { return closeQuickLook() }
        quickLookItems = selectedRow.map { urls(of: $0, forQuickLook: true) } ?? []
        guard !quickLookItems.isEmpty else { return NSSound.beep() }
        q.makeKeyAndOrderFront(nil)
        q.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
        q.reloadData()
    }

    func openSelected() {
        let u = selectedRow.map { urls(of: $0, forQuickLook: false) } ?? []
        guard !u.isEmpty else { return NSSound.beep() }
        hide()
        u.forEach { NSWorkspace.shared.open($0) }
    }

    func showTransformMenu() {
        guard table.numberOfSelectedRows == 1, let row = selectedRow,
              let menu = TransformMenu.menu(for: row, onPick: { [weak self] t in
                  guard let self else { return }
                  hide()
                  delegate?.popupTransform(row.clip.id, t)
              }) else { return NSSound.beep() }
        let r = table.rect(ofRow: table.selectedRow)
        menu.popUp(positioning: menu.items[1], at: NSPoint(x: r.maxX - 24, y: r.midY), in: table)
    }
}

// MARK: - the window

/// The popup's window: it takes the keyboard without activating Plasma.
final class PopupPanel: NSPanel {
    var onCancel: () -> Void = {}
    var onCommandKey: (NSEvent) -> Bool = { _ in false }
    var onQuickLookEnd: () -> Void = {}
    weak var quickLookSource: QLPreviewPanelDataSource?

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel() }
    override func performKeyEquivalent(with e: NSEvent) -> Bool { onCommandKey(e) || super.performKeyEquivalent(with: e) }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { panel.dataSource = quickLookSource }
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            onQuickLookEnd()
            if isVisible { makeKey() }
        }
    }
}

extension PopupController: QLPreviewPanelDataSource {
    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { quickLookItems.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { () -> NSURL? in
            quickLookItems.indices.contains(index) ? quickLookItems[index] as NSURL : nil
        }
    }
}

extension PopupController: NSWindowDelegate {
    func windowDidResignKey(_ n: Notification) {
        // Quick Look takes the keyboard while it's up; the popup stays open behind it.
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible { return }
        hide()
    }
}
