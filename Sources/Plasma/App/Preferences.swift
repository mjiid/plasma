import Carbon.HIToolbox
import Foundation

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


    /// 0 keeps clips forever.
    static var keepDays: Int {
        get { defaults.integer(forKey: "keepDays") }
        set { defaults.set(newValue, forKey: "keepDays") }
    }

    /// Whether the once-only note that passwords are no longer hidden was shown.
    static var toldPasswordsShow: Bool {
        get { defaults.bool(forKey: "toldPasswordsShow") }
        set { defaults.set(newValue, forKey: "toldPasswordsShow") }
    }

    /// Whether a password setting of 1.0.0 was ever changed.
    static var hadPasswordSetting: Bool { defaults.object(forKey: "secretsMode") != nil }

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
}

/// Settings for tests and scratch builds. Only a build run outside an app bundle reads them: a stray
/// variable must never change what happens to someone's real history.
enum TestEnvironment {
    static func value(_ name: String) -> String? {
        Bundle.main.bundleIdentifier == nil ? ProcessInfo.processInfo.environment[name] : nil
    }
}
