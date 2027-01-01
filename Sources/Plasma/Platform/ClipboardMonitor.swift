import AppKit

/// Tells when something new is copied. macOS has no copy event, so this checks the pasteboard's
/// change count (one cheap call): every 250 ms after activity, every second once quiet.
@MainActor
final class ClipboardMonitor {
    private static let fast: TimeInterval = 0.25
    private static let idle: TimeInterval = 1
    /// Fast checks with nothing new before slowing down (~15 s).
    private static let idleAfter = 60

    /// Answers false when the copy couldn't be saved yet: it's tried again at the next check.
    private let onChange: () -> Bool
    private var seen = Pasteboard.changeCount
    private var quiet = 0
    private var timer: Timer?

    init(onChange: @escaping () -> Bool) {
        self.onChange = onChange
        schedule(Self.fast)
    }

    /// Plasma wrote the pasteboard itself: not a copy to save.
    func ignoreCurrent() { seen = Pasteboard.changeCount }

    /// Checks now, rather than at the next tick.
    func check() {
        let count = Pasteboard.changeCount
        guard count != seen else {
            quiet += 1
            if quiet == Self.idleAfter { schedule(Self.idle) }
            return
        }
        let before = seen
        seen = count
        if quiet >= Self.idleAfter { schedule(Self.fast) }
        quiet = 0
        if !onChange() { seen = before }
    }

    private func schedule(_ interval: TimeInterval) {
        timer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        t.tolerance = interval / 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
