import Carbon.HIToolbox
import Foundation

/// What happens to copied passwords and keys. The raw values are what older versions saved.
enum SecretsMode: Int, CaseIterable {
    case hide = 0
    case dontSave = 1
    /// The default: hidden, deleted once pasted or after `Preferences.secretTTL`, and cleared
    /// from the clipboard too.
    case hideThenClear = 2

    var title: String {
        switch self {
        case .hideThenClear: "Hide, then clear"
        case .hide: "Hide, keep them"
        case .dontSave: "Don't save them"
        }
    }
}

struct Shortcut: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var label: String

    static let standard = Shortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey | shiftKey), label: "⇧⌘V")
}

/// The settings, kept in UserDefaults under the keys older versions used.
enum Preferences {
    private static var defaults: UserDefaults { .standard }

    static let keepDaysChoices: [(days: Int, title: String)] = [
        (0, "Forever"), (365, "1 year"), (90, "3 months"), (30, "1 month"), (7, "1 week"), (1, "1 day"),
    ]

    static var secretsMode: SecretsMode {
        get { defaults.object(forKey: "secretsMode").flatMap { SecretsMode(rawValue: $0 as? Int ?? -1) } ?? .hideThenClear }
        set { defaults.set(newValue.rawValue, forKey: "secretsMode") }
    }

    /// 0 keeps clips forever.
    static var keepDays: Int {
        get { defaults.integer(forKey: "keepDays") }
        set { defaults.set(newValue, forKey: "keepDays") }
    }

    /// Apps whose copies are never saved; Keychain Access and Passwords to begin with.
    static var ignoredApps: [String] {
        get {
            defaults.stringArray(forKey: "ignoredApps")
                ?? ["/System/Library/CoreServices/Applications/Keychain Access.app", "/System/Applications/Passwords.app"]
        }
        set { defaults.set(newValue, forKey: "ignoredApps") }
    }

    static func isIgnored(_ app: String) -> Bool {
        guard !app.isEmpty else { return false }
        let list = ignoredApps
        return list.contains(app) || list.contains((app as NSString).resolvingSymlinksInPath)
    }

    static var shortcut: Shortcut? {
        get {
            guard defaults.object(forKey: "hotkeyCode") != nil else { return nil }
            return Shortcut(keyCode: UInt32(defaults.integer(forKey: "hotkeyCode")),
                            modifiers: UInt32(defaults.integer(forKey: "hotkeyMods")),
                            label: defaults.string(forKey: "hotkeyLabel") ?? "?")
        }
        set {
            guard let s = newValue else {
                ["hotkeyCode", "hotkeyMods", "hotkeyLabel"].forEach(defaults.removeObject)
                return
            }
            defaults.set(Int(s.keyCode), forKey: "hotkeyCode")
            defaults.set(Int(s.modifiers), forKey: "hotkeyMods")
            defaults.set(s.label, forKey: "hotkeyLabel")
        }
    }

    /// How long passwords and keys stay: 10 minutes.
    static var secretTTL: UInt64 { TestEnvironment.value("PLASMA_SECRET_TTL").flatMap(UInt64.init).flatMap { $0 > 0 ? $0 : nil } ?? 600 }
}

/// Settings for tests and scratch builds. Only a build run outside an app bundle reads them: a stray
/// variable must never change what happens to someone's real history.
enum TestEnvironment {
    static func value(_ name: String) -> String? {
        Bundle.main.bundleIdentifier == nil ? ProcessInfo.processInfo.environment[name] : nil
    }
}
