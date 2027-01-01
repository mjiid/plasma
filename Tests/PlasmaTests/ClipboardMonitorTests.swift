import Testing
@testable import Plasma

@MainActor
struct ClipboardMonitorTests {
    /// No timer, workspace observer, preferences, or system pasteboard in these tests.
    private final class Source {
        var count = 0
        var front = "Notes"
        var captured: [String] = []
        var saved = true

        @MainActor func monitor() -> ClipboardMonitor {
            ClipboardMonitor(changeCount: { self.count }, frontApp: { self.front }, isIgnored: { $0 == "Passwords" }) {
                count, app in
                self.captured.append("\(app) \(count)")
                return self.saved
            }
        }
    }

    @Test(arguments: [false, true])
    func enteringAndLeavingIgnoredApp(pollFirst: Bool) {
        let source = Source()
        let monitor = source.monitor()
        source.front = "Passwords"
        source.count += 1
        if pollFirst { monitor.check() }
        monitor.check(entering: source.front)
        monitor.check()
        source.count += 1
        source.front = "Mail"
        if pollFirst { monitor.check() }
        monitor.check(entering: source.front)
        monitor.check()
        #expect(source.captured.isEmpty)
        source.count += 1
        monitor.check()
        #expect(source.captured == ["Mail 3"])
    }

    @Test(arguments: [false, true])
    func delayedNotificationsUseIntermediateApp(extraSwitch: Bool) {
        let source = Source()
        let monitor = source.monitor()
        source.count += 1
        source.front = "Mail"
        monitor.check()
        if extraSwitch { monitor.check(entering: "Calendar") }
        monitor.check(entering: "Passwords")
        monitor.check(entering: "Mail")
        monitor.check()
        #expect(source.captured.isEmpty)
        source.count += 1
        monitor.check()
        #expect(source.captured == ["Mail 2"])
    }

    @Test func capturesAllowedSwitchOnceAndRetriesOnlyWhileAllowed() {
        let source = Source()
        let monitor = source.monitor()
        source.count += 1
        source.front = "Mail"
        monitor.check()
        monitor.check(entering: source.front)
        monitor.check()
        #expect(source.captured == ["Notes 1"])
        source.saved = false
        source.count += 1
        monitor.check()
        source.front = "Passwords"
        monitor.check()
        monitor.check(entering: source.front)
        source.front = "Notes"
        monitor.check(entering: source.front)
        monitor.check()
        #expect(source.captured == ["Notes 1", "Mail 2"])
    }
}
