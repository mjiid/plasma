import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Going back to the app the popup opened over, and pasting there (needs Accessibility).
@MainActor
enum Paster {
    /// The app Plasma was opened over: where a pick is pasted.
    static var previous: NSRunningApplication?

    static var canPaste: Bool { AXIsProcessTrusted() }

    /// Remembers the app in front, unless it's Plasma.
    static func rememberFrontApp() {
        if let front = NSWorkspace.shared.frontmostApplication, front != .current { previous = front }
    }

    /// The app in front's path: almost always where a copy came from.
    static var frontAppPath: String {
        guard let front = NSWorkspace.shared.frontmostApplication, front != .current else { return "" }
        return front.bundleURL?.path ?? ""
    }

    /// Hands focus back and, if `paste` and allowed, presses ⌘V there. False when it couldn't paste.
    @discardableResult
    static func returnToPrevious(paste: Bool) -> Bool {
        // The popup doesn't activate Plasma, so usually that app never lost focus.
        if NSApp.isActive {
            NSApp.hide(nil)
            previous?.activate()
        }
        guard paste else { return true }
        guard canPaste else { return false }
        pasteWhenFront(previous, triesLeft: maxTries)
        return true
    }

    private static let maxTries = 80

    /// Presses ⌘V as soon as `app` is in front (checked every 5 ms, up to 400 ms) rather than after a
    /// fixed guess. The first check waits 15 ms so keyboard focus is back from the popup. If it never
    /// comes to the front nothing is pressed: the clip stays on the clipboard, not pasted elsewhere.
    private static func pasteWhenFront(_ app: NSRunningApplication?, triesLeft: Int) {
        let wait = triesLeft == maxTries ? 0.015 : 0.005
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            if app == nil || app!.isActive { pressCommandV() } else if triesLeft > 0 { pasteWhenFront(app, triesLeft: triesLeft - 1) }
        }
    }

    private static func pressCommandV() {
        let src = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
            e?.flags = .maskCommand
            e?.post(tap: .cgAnnotatedSessionEventTap)
        }
    }

    /// Asks for Accessibility: the system prompt, or its Settings pane if that was answered before.
    /// Then watches for two minutes, so turning it on works without a restart: `granted` once it's on,
    /// `stale` if it's still off after 20 s (macOS keeps the switch of an older build, which no longer counts).
    static func askForAccess(granted: @escaping @MainActor () -> Void, stale: @escaping @MainActor () -> Void = {}) {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary  // kAXTrustedCheckOptionPrompt
        if !AXIsProcessTrustedWithOptions(options) {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
        var left = 120
        accessWatch?.invalidate()
        accessWatch = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                left -= 1
                if canPaste || left <= 0 { accessWatch?.invalidate() }
                if canPaste { granted() } else if left == 100 { stale() }
            }
        }
    }

    private static var accessWatch: Timer?
}
