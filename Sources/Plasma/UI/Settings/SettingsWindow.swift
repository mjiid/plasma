import AppKit
import Carbon.HIToolbox
import ServiceManagement
import UniformTypeIdentifiers

@MainActor
protocol SettingsDelegate: AnyObject {
    var shortcut: Shortcut? { get }
    /// False if another app has that shortcut.
    func settingsSetShortcut(_ s: Shortcut) -> Bool
    /// False if the change was cancelled (it would delete clips).
    func settingsSetKeepDays(_ days: Int) -> Bool
    func settingsClearHistory()
    /// What the Encryption row says.
    var encryptionNote: String { get }
}

/// The Settings window, in the popup's look: frosted, with grouped rows on soft cards. Its
/// content is small, so every change simply lays it out again.
@MainActor
final class SettingsWindow: NSObject {
    private weak var delegate: SettingsDelegate?
    static let width: CGFloat = 520
    static let margin: CGFloat = 24
    /// How wide a card, and each row in it, is.
    static var cardWidth: CGFloat { width - 2 * margin }

    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 600),
                                  styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
    private let content = FlippedView()
    private var recorder: Any?
    private var recording = false
    /// A line under the shortcut: why the last one didn't take, or why login failed.
    private var shortcutNote = ""

    init(delegate: SettingsDelegate) {
        self.delegate = delegate
        super.init()
        window.title = "Plasma Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.contentView = Self.background(content)
    }

    func show() {
        refresh()
        if !window.isVisible { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    var isVisible: Bool { window.isVisible }

    /// Lays the window out again from the current settings, keeping its top edge in place.
    func refresh() {
        content.subviews.forEach { $0.removeFromSuperview() }
        var y: CGFloat = 38
        y = header(at: y)
        y = section("General", generalRows(), at: y)
        y = section("Privacy", privacyRows(), at: y)
        y = section("History", historyRows(), at: y)
        y = tips(at: y)
        let top = window.frame.maxY
        // As tall as it needs, up to the screen: past that it scrolls (a long ignored-apps list).
        let room = (window.screen ?? NSScreen.main).map { $0.visibleFrame.height - 40 } ?? y
        var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: Self.width, height: min(y, room)))
        frame.origin = NSPoint(x: window.frame.minX, y: top - frame.height)
        window.setFrame(frame, display: true)
        content.frame = NSRect(x: 0, y: 0, width: Self.width, height: y)
    }

    /// Lays out again once the control that changed something is done with the click: removing
    /// a switch or menu from inside its own action is asking for trouble.
    private func refreshSoon() { DispatchQueue.main.async { [weak self] in self?.refresh() } }

    // MARK: sections

    private func generalRows() -> [NSView] {
        let shortcut = delegate?.shortcut
        let label = recording ? "Type a shortcut…" : shortcut?.label ?? "Set shortcut…"
        var controls: [NSView] = [KeyChip(label, accent: recording, self, #selector(recordShortcut))]
        if let shortcut, shortcut != .standard, !recording {
            controls.insert(Self.textButton("Reset", .secondaryLabelColor, self, #selector(resetShortcut)), at: 0)
        }
        let status = shortcut == nil ? "Shortcut unavailable. Choose another." : "Opens Plasma over any app."
        let note = recording ? "Use ⌘, ⌥ or ⌃ with a key. esc cancels." : shortcutNote.isEmpty ? status : shortcutNote

        let login = NSSwitch()
        login.controlSize = .small
        login.sizeToFit()
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        login.target = self
        login.action = #selector(loginToggled(_:))

        let canPaste = Paster.canPaste
        let paste: NSView = canPaste ? Self.value("On") : Self.textButton("Allow…", Style.violet, self, #selector(openAccessibility))
        return [
            SettingRow(title: "Shortcut", detail: note, controls: controls),
            SettingRow(title: "Open at login", detail: "Starts Plasma when you log in.", controls: [login]),
            SettingRow(title: "Auto-paste", detail: canPaste ? "↵ pastes into the app you were in." : "↵ only copies. Allow Plasma under Accessibility to paste.",
                controls: [paste]),
        ]
    }

    private func privacyRows() -> [NSView] {
        var rows: [NSView] = [
            SettingRow(title: "Ignored apps", detail: "Skip copies while these apps are in front. Background copies can still be saved. Private clipboard markers are always respected.",
                controls: [Self.textButton("Add App…", Style.violet, self, #selector(addApp))]),
        ]
        for (i, path) in Preferences.ignoredApps.enumerated() {
            let remove = Self.symbolButton("minus.circle", self, #selector(removeApp(_:)))
            remove.tag = i
            rows.append(AppRow(path: path, remove: remove))
        }
        rows.append(SettingRow(title: "Encryption", detail: delegate?.encryptionNote ?? "", controls: []))
        return rows
    }

    private func historyRows() -> [NSView] {
        let keep = Self.menu(Preferences.keepDaysChoices.map(\.title),
                             selected: Preferences.keepDaysChoices.firstIndex { $0.days == Preferences.keepDays } ?? 0,
                             self, #selector(keepChanged(_:)))
        return [
            SettingRow(title: "Keep history", detail: "Pinned clips are always kept.", controls: [keep]),
            SettingRow(title: "Clear history", detail: "Deletes every clip except pinned ones.",
                controls: [Self.textButton("Clear…", .systemRed, self, #selector(clearHistory))]),
        ]
    }

    // MARK: layout

    /// The app's icon, name and version.
    private func header(at y: CGFloat) -> CGFloat {
        let icon = NSImageView(image: NSApp.applicationIconImage ?? NSImage())
        icon.frame = NSRect(x: Self.margin - 3, y: y, width: 38, height: 38)
        content.addSubview(icon)
        let name = Style.label("Plasma", 17, weight: .semibold)
        name.frame = NSRect(x: Self.margin + 42, y: y + 1, width: 300, height: 21)
        content.addSubview(name)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let sub = Style.label(["Settings", version.map { "version \($0)" }].compactMap { $0 }.joined(separator: "  ·  "), 12, .secondaryLabelColor)
        sub.frame = NSRect(x: Self.margin + 42, y: y + 21, width: 300, height: 16)
        content.addSubview(sub)
        return y + 58
    }

    /// A small-caps title over a card of rows split by hairlines.
    private func section(_ title: String, _ rows: [NSView], at y: CGFloat) -> CGFloat {
        let caption = NSTextField(labelWithAttributedString: Style.caps(title))
        caption.frame = NSRect(x: Self.margin + 4, y: y, width: 200, height: 14)
        content.addSubview(caption)
        let card = Card(frame: NSRect(x: Self.margin, y: y + 20, width: Self.cardWidth, height: 0))
        var h: CGFloat = 0
        for (i, row) in rows.enumerated() {
            if i > 0 { card.addSubview(Style.hairline(NSRect(x: 16, y: h, width: Self.cardWidth - 32, height: 1))) }
            row.frame.origin = NSPoint(x: 0, y: h)
            card.addSubview(row)
            h += row.frame.height
        }
        card.frame.size.height = h
        content.addSubview(card)
        return card.frame.maxY + 22
    }

    /// Search filters and the less obvious keys, quietly, under the last card.
    private func tips(at y: CGFloat) -> CGFloat {
        let text = NSMutableAttributedString()
        let token = Style.attrs(.monospacedSystemFont(ofSize: 11, weight: .medium), .secondaryLabelColor, spacing: 5)
        let keyCap = Style.attrs(.systemFont(ofSize: 11, weight: .semibold), .secondaryLabelColor, spacing: 5)
        let plain = Style.attrs(.systemFont(ofSize: 11), .tertiaryLabelColor, spacing: 5)
        for (i, f) in ["is:image", "is:file", "is:link", "is:pinned", "is:today", "from:Safari"].enumerated() {
            text.append(NSAttributedString(string: (i > 0 ? "   " : "") + f, attributes: token))
        }
        text.append(NSAttributedString(string: "\n", attributes: plain))
        for (i, (key, does)) in [("⇧↵", "copy only"), ("⌥↵", "plain text"), ("⌘T", "transform"), ("⌘Y", "Quick Look"),
                                 ("⌘O", "open"), ("⌘Z", "undo")].enumerated() {
            text.append(NSAttributedString(string: (i > 0 ? "    " : "") + key + " ", attributes: keyCap))
            text.append(NSAttributedString(string: does, attributes: plain))
        }
        let label = NSTextField(labelWithAttributedString: text)
        label.maximumNumberOfLines = 0
        label.preferredMaxLayoutWidth = Self.cardWidth - 8
        let h = label.fittingSize.height
        label.frame = NSRect(x: Self.margin + 4, y: y, width: Self.cardWidth - 8, height: h)
        content.addSubview(label)
        return y + h + 22
    }

    /// The frosted window body, tinted like the popup's.
    private static func background(_ content: NSView) -> NSView {
        let body = NSVisualEffectView()
        body.material = .underWindowBackground
        body.blendingMode = .behindWindow
        body.state = .followsWindowActiveState
        let tint = NSBox()
        tint.boxType = .custom
        tint.borderWidth = 0
        tint.fillColor = NSColor(name: nil) { a in
            a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 0, alpha: 0.28) : NSColor(white: 1, alpha: 0.35)
        }
        tint.autoresizingMask = [.width, .height]
        body.addSubview(tint)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = content
        scroll.autoresizingMask = [.width, .height]
        body.addSubview(scroll)
        return body
    }

    // MARK: controls

    private static func textButton(_ title: String, _ color: NSColor, _ target: AnyObject, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: target, action: action)
        b.isBordered = false
        b.attributedTitle = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: color])
        b.sizeToFit()
        return b
    }

    private static func symbolButton(_ name: String, _ target: AnyObject, _ action: Selector) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: name, accessibilityDescription: "Remove") ?? NSImage(), target: target, action: action)
        b.isBordered = false
        b.symbolConfiguration = .init(pointSize: 14, weight: .regular)
        b.contentTintColor = .tertiaryLabelColor
        b.frame.size = NSSize(width: 20, height: 20)
        return b
    }

    /// A borderless menu: the choice and a small chevron, in the label color.
    private static func menu(_ titles: [String], selected: Int, _ target: AnyObject, _ action: Selector) -> NSPopUpButton {
        let m = NSPopUpButton()
        m.addItems(withTitles: titles)
        m.selectItem(at: selected)
        m.isBordered = false
        m.font = .systemFont(ofSize: 13, weight: .medium)
        m.target = target
        m.action = action
        m.sizeToFit()
        return m
    }

    private static func value(_ s: String) -> NSTextField {
        let t = Style.label(s, 13, .secondaryLabelColor, weight: .medium)
        t.sizeToFit()
        return t
    }

    // MARK: actions

    @objc private func recordShortcut() {
        if recording { return stopRecording() }
        recording = true
        shortcutNote = ""
        refreshSoon()
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            // A key for another window (Settings closed, the popup open) stops recording.
            let mine = MainActor.assumeIsolated {
                guard let self, e.window === self.window else { self?.stopRecording(); return false }
                self.recorded(e)
                return true
            }
            return mine ? nil : e
        }
    }

    private func recorded(_ e: NSEvent) {
        defer { stopRecording() }
        if e.keyCode == UInt16(kVK_Escape) { return }
        let m = e.modifierFlags
        guard !m.intersection([.command, .option, .control]).isEmpty else { NSSound.beep(); return }
        var mods = 0
        if m.contains(.command) { mods |= cmdKey }
        if m.contains(.shift) { mods |= shiftKey }
        if m.contains(.option) { mods |= optionKey }
        if m.contains(.control) { mods |= controlKey }
        var key = e.charactersIgnoringModifiers?.uppercased() ?? ""
        if key == " " { key = "Space" }
        else if key.unicodeScalars.first.map({ $0.value < 32 || $0.value == 127 }) ?? true { key = "key \(e.keyCode)" }
        let name = (m.contains(.control) ? "⌃" : "") + (m.contains(.option) ? "⌥" : "") + (m.contains(.shift) ? "⇧" : "") + (m.contains(.command) ? "⌘" : "") + key
        let s = Shortcut(keyCode: UInt32(e.keyCode), modifiers: UInt32(mods), label: name)
        shortcutNote = delegate?.settingsSetShortcut(s) == true ? "" : "\(name) is taken by another app. Try another."
    }

    private func stopRecording() {
        if let recorder { NSEvent.removeMonitor(recorder) }
        recorder = nil
        recording = false
        refreshSoon()
    }

    @objc private func resetShortcut() {
        shortcutNote = delegate?.settingsSetShortcut(.standard) == true ? "" : "⇧⌘V is taken. Your shortcut is unchanged."
        refreshSoon()
    }

    @objc private func loginToggled(_ sender: NSSwitch) {
        let on = sender.state == .on
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            shortcutNote = "Open at login works from Plasma.app."
        }
        refreshSoon()
    }

    @objc private func openAccessibility() { Paster.askForAccess(granted: { [weak self] in self?.refresh() }) }

    @objc private func keepChanged(_ sender: NSPopUpButton) {
        let choices = Preferences.keepDaysChoices
        guard delegate?.settingsSetKeepDays(choices[max(0, sender.indexOfSelectedItem)].days) == true else {
            return sender.selectItem(at: choices.firstIndex { $0.days == Preferences.keepDays } ?? 0)
        }
    }

    @objc private func clearHistory() { delegate?.settingsClearHistory() }

    @objc private func addApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.message = "Skip copies while these apps are in front."
        guard panel.runModal() == .OK else { return }
        var list = Preferences.ignoredApps
        for u in panel.urls where !list.contains(u.path) { list.append(u.path) }
        Preferences.ignoredApps = list
        refreshSoon()
    }

    @objc private func removeApp(_ sender: NSButton) {
        guard Preferences.ignoredApps.indices.contains(sender.tag) else { return }
        Preferences.ignoredApps.remove(at: sender.tag)
        refreshSoon()
    }
}
