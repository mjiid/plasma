import CommonCrypto
import Foundation

/// The history key: a random 32-byte file only this user can read, left out of backups, so copies
/// of the history (Time Machine, sync, apps that scan files) can't be read on their own.
///
/// It doesn't stop someone using this account; the Keychain would, but unsigned builds make
/// macOS ask for it after every update. Move it there once releases are signed.
public enum KeyFile {
    public enum Failure: Error, Equatable {
        case unreadable(path: String)
        case damaged(path: String)
        case unsaved(path: String)

        public var message: String {
            switch self {
            case let .unreadable(path): "\(path) can't be read."
            case let .damaged(path): "\(path) is damaged."
            case let .unsaved(path): "Couldn't save the key file at \(path)."
            }
        }
    }

    /// Opens the key in `dir`, making one the first time. A history encrypted with a key that's
    /// gone is moved aside (`*.locked`) first, never overwritten.
    public static func open(in dir: URL) -> Result<AESSealer, Failure> {
        let fm = FileManager.default
        let path = dir.appendingPathComponent(".key")
        if let key = try? Data(contentsOf: path) {
            return key.count == 32 ? .success(AESSealer(masterKey: [UInt8](key))) : .failure(.damaged(path: path.path))
        }
        // There but unreadable: making a new key would lose the history for good.
        if fm.fileExists(atPath: path.path) { return .failure(.unreadable(path: path.path)) }

        if startsSealed(dir.appendingPathComponent("history.json")) || startsSealed(dir.appendingPathComponent("history.log")) {
            for name in ["history.json", "history.log", "images"] {
                let from = dir.appendingPathComponent(name)
                guard fm.fileExists(atPath: from.path) else { continue }
                var to = from.appendingPathExtension("locked"), n = 2
                while fm.fileExists(atPath: to.path) { to = from.appendingPathExtension("locked.\(n)"); n += 1 }
                // Moved aside or no new key: the first save under it would replace that history.
                guard (try? fm.moveItem(at: from, to: to)) != nil else { return .failure(.unsaved(path: path.path)) }
            }
        }
        var key = [UInt8](repeating: 0, count: 32)
        guard CCRandomGenerateBytes(&key, 32) == kCCSuccess else { return .failure(.unsaved(path: path.path)) }
        let tmp = path.appendingPathExtension("new")
        try? fm.removeItem(at: tmp)
        guard fm.createFile(atPath: tmp.path, contents: Data(key), attributes: [.posixPermissions: 0o600]),
              rename(tmp.path, path.path) == 0 else { return .failure(.unsaved(path: path.path)) }
        var url = path
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return .success(AESSealer(masterKey: key))
    }

    private static func startsSealed(_ file: URL) -> Bool {
        guard let h = FileHandle(forReadingAtPath: file.path) else { return false }
        defer { try? h.close() }
        return h.readData(ofLength: 5) == Data("PLS1:".utf8)
    }
}
