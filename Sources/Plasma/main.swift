/// Plasma, the clipboard that never forgets and never bloats: ⇧⌘V (or the menu-bar icon) opens a
/// search popup over any app; ↵ pastes the pick back where you were.
import AppKit
import PlasmaCore

let dir = HistoryStore.defaultDir()
let historyLock: FileHandle
do {
    guard let lock = try SingleInstance.claim(in: dir) else {
        SingleInstance.showRunningInstance()
        exit(0)
    }
    historyLock = lock
} catch {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let alert = NSAlert()
    alert.messageText = "Plasma couldn't lock its history"
    alert.informativeText = "\(error.localizedDescription) Check access to \(dir.path) and reopen Plasma. Your history is untouched."
    app.activate(ignoringOtherApps: true)
    alert.runModal()
    exit(EXIT_FAILURE)
}

/// Opens the history key and the history. Without the key the history can't be read, and saving
/// would replace it: then Plasma runs without touching it this session.
@MainActor
func launch() -> AppController {
    let sealer: Result<AESSealer, KeyFile.Failure> = TestEnvironment.value("PLASMA_TEST_KEY").map { .success(AESSealer(passphrase: $0)) }
        ?? KeyFile.open(in: dir)
    switch sealer {
    case let .failure(why):
        let a = NSAlert()
        a.messageText = "Plasma couldn't open its history key"
        a.informativeText = why.message + " Your history is untouched; nothing is saved until this is fixed."
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
        let note: String = switch why {
        case .unreadable: "Locked: the key file can't be read."
        case .damaged: "Locked: the key file is damaged."
        case .unsaved: "Locked: the key file couldn't be saved."
        }
        let app = AppController(history: History(), store: nil, encryptionNote: note)
        app.lockedNote = "Couldn't open your history key. Nothing is saved; quit and reopen to try again."
        app.start()
        return app
    case let .success(sealer):
        let store = HistoryStore(dir: dir, sealer: sealer)
        let loaded = store.load()
        guard loaded.safeToSave else {
            let app = AppController(history: loaded.history, store: nil, encryptionNote: "Locked: part of your history can't be read or copied aside.")
            app.lockedNote = "Part of your history can't be read, and couldn't be copied aside. Nothing is saved until this is fixed."
            app.start()
            return app
        }
        let app = AppController(history: loaded.history, store: store,
                                encryptionNote: "On. History and images are encrypted (AES-256). The key is a private file only your account can read, left out of backups.")
        // Folds changes logged last time into history.json (and encrypts one saved by an older
        // version), so the log starts empty.
        var problem: String?
        if store.needsCompaction {
            do { try store.save(loaded.history) } catch { problem = "Couldn't save your history" }
        }
        if !loaded.intact { problem = "Part of your history couldn't be read; it was kept aside." }
        app.start()
        if let problem { app.say(problem) }
        return app
    }
}

MainActor.assumeIsolated {
    Attachments.removeTempFiles()
    atexit { Attachments.removeTempFiles() }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    // Nothing drains autoreleased objects before the run loop starts: without a pool, every
    // temporary buffer from loading the history would stay for the life of the app.
    let controller = autoreleasepool { launch() }
    withExtendedLifetime((controller, historyLock)) { app.run() }
}
