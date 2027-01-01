import AppKit

/// Tells when something new is copied. macOS has no copy event, so this checks the pasteboard's
/// change count (one cheap call): every 250 ms after activity, every second once quiet.
@MainActor
final class ClipboardMonitor {
    private static let fast: TimeInterval = 0.25
    private static let idle: TimeInterval = 1
    /// Fast checks with nothing new before slowing down (~15 s).
    private static let idleAfter = 60

    private let changeCount: () -> Int
    private let frontApp: () -> String
    private let isIgnored: (String) -> Bool
    /// Called only after checking the possible sources. False retries the copy on the next tick.
    private let onChange: (_ count: Int, _ source: String) -> Bool
    private var seen: Int
    private var lastFront: String
    private var quiet = 0
    private var timer: Timer?

    init(changeCount: @escaping () -> Int = { Pasteboard.changeCount },
         frontApp: @escaping () -> String = { Paster.frontAppPath },
         isIgnored: @escaping (String) -> Bool = Preferences.isIgnored,
         onChange: @escaping (Int, String) -> Bool) {
        self.changeCount = changeCount
        self.frontApp = frontApp
        self.isIgnored = isIgnored
        self.onChange = onChange
        lastFront = frontApp()
        seen = changeCount()
    }

    func start() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            // When the main thread is busy, several queued activations can have the same
            // live foreground app. Keep each notification's identity, including ignored apps.
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app != .current, let path = app.bundleURL?.path else { return }
            MainActor.assumeIsolated { self?.check(entering: path) }
        }
        schedule(Self.fast)
    }

    /// Plasma wrote the pasteboard itself: not a copy to save.
    func ignoreCurrent() { seen = changeCount() }

    /// Checks now, rather than at the next tick.
    func check(entering: String? = nil) {
        defer { if let entering { lastFront = entering } }
        let count = changeCount()
        guard count != seen else {
            quiet += 1
            if quiet == Self.idleAfter { schedule(Self.idle) }
            return
        }
        let live = frontApp()
        // A timer or popup check can run before the activation notification. Exclude the
        // copy if either endpoint or the currently visible app is ignored.
        if isIgnored(lastFront) || (entering.map(isIgnored) ?? false) || (live != lastFront && isIgnored(live)) {
            seen = count
            return
        }
        // Wait for the intervening notifications before attributing a switch. An ignored
        // app may have been active in between, even if both endpoints are allowed.
        if !live.isEmpty, live != (entering ?? lastFront) { return }
        let before = seen
        seen = count
        if quiet >= Self.idleAfter { schedule(Self.fast) }
        quiet = 0
        if !onChange(count, lastFront), seen == count { seen = before }
    }

    private func schedule(_ interval: TimeInterval) {
        timer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        t.tolerance = interval / 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
