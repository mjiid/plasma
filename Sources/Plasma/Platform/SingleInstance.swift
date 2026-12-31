import Foundation

/// One Plasma per user, so two never write the same history.
enum SingleInstance {
    private static let openNote = Notification.Name("app.plasma.clipboard.open")

    /// Takes the lock in `dir`, held until this process exits. If another copy has it, asks that one
    /// to open its popup and answers false.
    static func claim(in dir: URL) -> Bool {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.appendingPathComponent(".lock").path, O_CREAT | O_RDWR, 0o600)
        // No lock file means a folder it can't write to: run anyway, saving will report the problem.
        if fd < 0 || flock(fd, LOCK_EX | LOCK_NB) == 0 { return true }
        DistributedNotificationCenter.default().postNotificationName(openNote, object: nil, userInfo: nil, deliverImmediately: true)
        return false
    }

    /// Calls `open` when a second copy is launched.
    static func onSecondLaunch(_ open: @escaping @MainActor () -> Void) {
        DistributedNotificationCenter.default().addObserver(forName: openNote, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated(open)
        }
    }
}
