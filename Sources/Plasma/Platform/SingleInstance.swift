import Foundation

/// One Plasma per user, so two never write the same history.
enum SingleInstance {
    private static let openNote = Notification.Name("app.plasma.clipboard.open")

    /// Keep the handle open while using the history. Only contention means another copy owns it.
    static func claim(in dir: URL) throws -> FileHandle? {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.appendingPathComponent(".lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { return FileHandle(fileDescriptor: fd, closeOnDealloc: true) }
        let code = errno
        close(fd)
        if code == EWOULDBLOCK { return nil }
        throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }

    static func showRunningInstance() {
        DistributedNotificationCenter.default().postNotificationName(openNote, object: nil, userInfo: nil, deliverImmediately: true)
    }

    /// Calls `open` when a second copy is launched.
    static func onSecondLaunch(_ open: @escaping @MainActor () -> Void) {
        DistributedNotificationCenter.default().addObserver(forName: openNote, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated(open)
        }
    }
}
