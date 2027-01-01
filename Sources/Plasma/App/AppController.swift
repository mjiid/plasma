import AppKit
import PlasmaCore

/// Owns the history and turns what happens (a copy, a pick in the popup, a setting) into changes
/// to it. Every change is an `Op`: applied to the history, then logged, so the history on disk
/// always matches the one on screen.
@MainActor
final class AppController {
    /// Deletes ⌘Z can bring back.
    private static let undoDepth = 50
    /// At launch, images saved before their text was read get read, at most this many.
    private static let backfillOCR = 500

    private var history: History
    private var search = Search()
    private var query = ""
    private var results: [Int] = []
    /// nil when the history key couldn't be opened: then nothing is saved this session, so the
    /// history on disk can't be replaced by an empty one.
    private let store: HistoryStore?
    private let attachments: Attachments?
    /// Files beside the history are only cleaned up when nothing was copied aside unread: they
    /// may be its files.
    private let tidy: Bool
    let encryptionNote: String
    /// Shown each time the popup opens while nothing is being saved.
    var lockedNote: String?
    private var deleted: [(clip: Clip, pos: Int)] = []

    private let recognizer = TextRecognizer()
    private lazy var popup = PopupController(attachments: attachments)
    private lazy var statusItem = StatusItem(delegate: self, attachments: attachments)
    private lazy var settings = SettingsWindow(delegate: self)
    private lazy var hotKey = HotKey(onPress: { [weak self] in self?.popup.toggle() })
    private var monitor: ClipboardMonitor?
    private var sweeper: Timer?

    init(history: History, store: HistoryStore?, encryptionNote: String) {
        self.history = history
        self.store = store
        self.attachments = store.map { Attachments(store: $0) }
        self.tidy = store.map { !$0.hasAside } ?? false
        self.encryptionNote = encryptionNote
    }

    func start() {
        // Versions before 1.0.1 hid copies that looked like passwords: say once, before anything
        // shows or is saved, that they now don't. ("Don't save them" may have left no history.)
        if store != nil, !Preferences.toldPasswordsShow {
            if history.nextId > 1 || Preferences.hadPasswordSetting { tellPasswordsShow() }
            Preferences.toldPasswordsShow = true
        }
        popup.delegate = self
        hotKey.start(preferred: Preferences.shortcut)
        shortcutChanged()
        SingleInstance.onSecondLaunch { [weak self] in if self?.popup.isOpen == false { self?.popup.show() } }
        monitor = ClipboardMonitor { [weak self] count, source in
            self?.clipboardChanged(count, app: source) ?? true
        }
        monitor?.start()
        // "Keep history": clips past the chosen age go about once an hour.
        sweeper = Timer.scheduledTimer(withTimeInterval: 3_600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.prune() }
        }
        sweeper?.tolerance = 360
        if tidy { cleanUpFiles() }
        for c in history.clips.lazy.filter({ $0.kind == .image && !$0.imageRead }).prefix(Self.backfillOCR) { readText(in: c) }
        prune()
        Style.prewarm(apps: history.apps)
        // First run: open once so people see what they just installed.
        if history.nextId == 1 { popup.show() } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.popup.prewarm() }
        }
    }

    func say(_ text: String) { popup.say(text) }

    // MARK: changing the history

    /// Applies `op`, and logs it if it changed anything. False when the change couldn't be saved.
    @discardableResult
    private func perform(_ op: Op) -> Bool {
        let version = history.version
        history.apply(op)
        guard history.version != version, let store else { return true }
        do { try store.record(op, in: history) } catch { say("Couldn't save your history"); return false }
        return true
    }

    @discardableResult
    private func delete(_ ids: [UInt64]) -> Bool {
        guard !ids.isEmpty else { return true }
        history.delete(Set(ids))
        guard let store else { return true }
        do { try store.record(ids.map { .delete(id: $0) }, in: history) } catch { say("Couldn't save your history"); return false }
        return true
    }

    /// Searches again and redraws the list. Closed, there's nothing to draw: opening does it.
    private func refresh(keep: UInt64? = nil) {
        guard popup.isOpen else { return }
        results = search.find(Query(query), in: history, today: Self.today)
        let rows = results.prefix(Search.shown).map { Row(clip: history.clips[$0], flags: history.meta[$0].flags) }
        popup.update(rows: Array(rows), total: results.count, keep: keep, hasAny: !history.clips.isEmpty)
    }

    // MARK: copies

    /// False when an image couldn't be saved, so the monitor tries the copy again.
    private func clipboardChanged(_ copy: Int, app: String) -> Bool {
        guard !Pasteboard.isPrivate else { return true }
        let now = Self.now
        // Files first (Finder also puts their names as text), then text, then an image (Office
        // apps put a picture of the text alongside it).
        var kind = Clip.Kind.files
        let files = Pasteboard.readFiles()
        var text = Pasteboard.fileList(files)
        guard files.isEmpty || text != nil else { return true } // Never fall back to the text of an ambiguous file list.
        if text == nil { kind = .text; text = Pasteboard.readText() }
        let image = text == nil ? Pasteboard.readImage() : nil
        let rich = kind == .text ? Pasteboard.readRich() : nil
        // All of it from one copy: if another came meanwhile, the next check takes that one.
        guard Pasteboard.changeCount == copy else { return true }
        if let image {
            kind = .image
            text = attachments?.saveImage(image)
            if text == nil { return attachments == nil }  // not saved: try again, unless nothing is saved
        }
        guard let text else { return true }
        // Formatting follows the latest copy, even of text already there.
        if kind == .text { attachments?.keepRich(rich, for: text) }
        let version = history.version
        perform(.add(id: history.nextId, text: text, app: app, at: now, kind: kind))
        guard history.version != version, let added = history.clips.first else { return true }
        if kind == .image { readText(in: added) }
        refresh(keep: popup.selectedId)
        return true
    }

    private func readText(in clip: Clip) {
        guard store != nil, !clip.imageRead, let load = attachments?.loader(forImage: clip.imageName) else { return }
        let name = clip.imageName
        // A failed read (nil) leaves the image unread, to try again next launch.
        recognizer.read(load) { [weak self] text in if let text { self?.textRead(name: name, text: text) } }
    }

    private func textRead(name: String, text: String) {
        guard let c = history.image(named: name) else { return }
        perform(.retext(id: c.id, text: "\(Presentation.firstLine(c.text))\n\(name)\n\(text)"))
        refresh(keep: popup.selectedId)
    }

    // MARK: pasting

    /// Puts a clip back on the clipboard as what it was.
    private func write(_ c: Clip, plain: Bool) -> Bool {
        switch c.kind {
        case .text: return Pasteboard.write(text: c.text, rich: plain ? nil : attachments?.rich(for: c.text))
        case .image: return attachments?.png(named: c.imageName).map(Pasteboard.write(png:)) ?? false
        case .files: return Pasteboard.write(files: c.text)
        }
    }

    private func paste(_ ids: [UInt64], mode: PasteMode) {
        if ids.count == 1 {
            guard let c = history.find(ids[0]) else { return }
            guard write(c, plain: mode == .plain) else { return say("Couldn't copy that clip") }
            Paster.returnToPrevious(paste: mode != .copyOnly)
            monitor?.ignoreCurrent()
            if history.clips.first?.id != c.id {
                // A clip used again moves to the top, still from the app it was copied in (the
                // monitor would credit whatever app is in front).
                perform(.add(id: history.nextId, text: c.text, app: c.app, at: Self.now, kind: c.kind))
            }
            return
        }
        let text = Presentation.joined(ids, in: history)
        guard !text.isEmpty, Pasteboard.write(text: text) else { return say("Nothing to paste: images and files are left out") }
        // Not saved as a clip of its own: the clips it came from are already there.
        monitor?.ignoreCurrent()
        Paster.returnToPrevious(paste: mode != .copyOnly)
    }

    // MARK: upkeep

    private func prune() {
        let days = UInt64(Preferences.keepDays)
        guard days > 0 else { return }
        let gone = history.expired(before: Self.now - days * 86_400)
        guard !gone.isEmpty else { return }
        // Files go only once the change is saved: else the history on disk still needs them.
        guard delete(gone) else { return refresh(keep: popup.selectedId) }
        cleanUpFiles()
        refresh(keep: popup.selectedId)
    }

    /// Removes images and formatting no clip uses, keeping those of deletes ⌘Z can bring back.
    private func cleanUpFiles() {
        attachments?.removeUnused(keeping: history.clips, undoable: deleted.map(\.clip), tidy: tidy)
    }

    private func shortcutChanged() {
        popup.shortcutLabel = shortcut?.label ?? ""
        statusItem.shortcutLabel = popup.shortcutLabel
    }

    private func confirmClear() {
        let a = NSAlert()
        a.messageText = "Clear your clipboard history?"
        a.informativeText = "Pinned clips stay. This can't be undone."
        a.addButton(withTitle: "Clear")
        a.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        guard perform(.clear(before: history.nextId)) else { return refresh() }
        deleted.removeAll()  // what was deleted before can't come back with ⌘Z either
        attachments?.removeTempCopies()
        cleanUpFiles()
        refresh()
    }

    private func tellPasswordsShow() {
        let a = NSAlert()
        a.messageText = "Plasma no longer hides passwords"
        a.informativeText = "Earlier password settings no longer apply: passwords are saved and shown like any clip, including ones saved before, and pasting no longer clears them. Delete any you don't want with ⌘⌫, or clear your history.\n\nCopies marked private, and copies made while an ignored app is in front, are still never saved."
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Clear History…")
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertSecondButtonReturn { confirmClear() }
    }

    private static var now: UInt64 { UInt64(Date().timeIntervalSince1970) }
    private static var today: UInt64 { UInt64(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970) }
}

// MARK: - the popup

extension AppController: PopupDelegate {
    func popupOpened() {
        // A copy made just now may not have been noticed yet (checks run up to a second apart).
        monitor?.check()
        query = ""
        refresh()
        if let lockedNote { say(lockedNote) }
    }

    func popupQueryChanged(_ q: String) {
        query = q
        refresh()
    }

    func popupChose(_ ids: [UInt64], mode: PasteMode) { paste(ids, mode: mode) }

    func popupTogglePin(_ id: UInt64) {
        guard let c = history.find(id) else { return }
        perform(.pin(id: id, on: !c.pinned))
        refresh(keep: id)
    }

    func popupDelete(_ id: UInt64) {
        guard let pos = history.index(of: id), let k = results.firstIndex(where: { history.clips[$0].id == id }) else { return }
        // The selection moves to the row after, or before it at the end.
        let next = k + 1 < results.count ? results[k + 1] : k > 0 ? results[k - 1] : nil
        let keep = next.map { history.clips[$0].id }
        let clip = history.clips[pos]
        deleted.append((clip, pos))
        if deleted.count > Self.undoDepth { deleted.removeFirst() }
        if delete([id]) {
            if clip.kind == .image { attachments?.removeTempCopy(ofImage: clip.imageName) }
            say("Deleted — undo ⌘Z")
        }
        refresh(keep: keep)
    }

    func popupUndoDelete() -> Bool {
        guard let last = deleted.popLast() else { return false }
        let saved = perform(.restore(clip: last.clip, pos: last.pos))
        let restored = history.find(last.clip.id) != nil
        if saved { say(restored ? "Restored" : "Already copied again") }
        refresh(keep: restored ? last.clip.id : popup.selectedId)
        return true
    }

    func popupTransform(_ id: UInt64, _ transform: Transform) {
        // The result is copied like anything else, so it's saved as a clip of its own.
        guard let c = history.find(id), c.kind == .text, let t = transform.apply(c.text), Pasteboard.write(text: t) else {
            return say("That doesn't work on this clip")
        }
        Paster.returnToPrevious(paste: true)
    }

    func popupOpenSettings() { settings.show() }
}

// MARK: - the menu-bar icon

extension AppController: StatusItemDelegate {
    func statusItemToggled() { popup.toggle() }

    func statusItemRecent() -> [Row] {
        monitor?.check()
        var s = Search()
        return s.find(Query(""), in: history, today: Self.today).prefix(10).map { Row(clip: history.clips[$0], flags: history.meta[$0].flags) }
    }

    func statusItemChose(_ id: UInt64) { paste([id], mode: .paste) }
    func statusItemOpenSettings() { settings.show() }
    func statusItemClearHistory() { confirmClear() }
}

// MARK: - Settings

extension AppController: SettingsDelegate {
    var shortcut: Shortcut? { hotKey.shortcut }

    func settingsSetShortcut(_ s: Shortcut) -> Bool {
        guard hotKey.set(s) else { return false }
        Preferences.shortcut = s == .standard ? nil : s
        shortcutChanged()
        return true
    }

    func settingsSetKeepDays(_ days: Int) -> Bool {
        let gone = days > 0 ? history.expired(before: Self.now - UInt64(days) * 86_400).count : 0
        if gone > 0 {
            let a = NSAlert()
            a.messageText = "Delete \(gone.formatted()) clip\(gone == 1 ? "" : "s")?"
            a.informativeText = "Unpinned clips older than that go now. This can't be undone."
            a.addButton(withTitle: "Delete")
            a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return false }
        }
        Preferences.keepDays = days
        prune()
        return true
    }
    func settingsClearHistory() { confirmClear() }
}
