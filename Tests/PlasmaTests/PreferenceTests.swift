import Foundation
import Testing
@testable import Plasma

struct PreferenceTests {
    @MainActor @Test func failedResetKeepsShortcutThroughRelaunch() {
        let custom = Shortcut(keyCode: 2, modifiers: Shortcut.standard.modifiers, label: "⇧⌘D")
        let saved: Shortcut? = custom
        let key = HotKey(register: { $0 == custom })
        key.start(preferred: saved)
        #expect(!key.set(.standard))
        #expect(key.shortcut == custom && saved == custom)
        let next = HotKey(register: { _ in true })
        next.start(preferred: saved)
        #expect(next.shortcut == custom)
        #expect(next.set(.standard))
        #expect(next.shortcut == .standard)
    }

    @MainActor @Test func startupReportsOnlyRegisteredKeys() {
        let custom = Shortcut(keyCode: 2, modifiers: Shortcut.standard.modifiers, label: "⇧⌘D")
        let unavailable = HotKey(register: { _ in false })
        unavailable.start(preferred: custom)
        #expect(unavailable.shortcut == nil)
        let fallback = HotKey(register: { $0 == .standard })
        fallback.start(preferred: custom)
        #expect(fallback.shortcut == .standard)
    }

    @MainActor @Test func fileClipsRequireUnambiguousPaths() throws {
        let valid = ["/tmp/one", "/tmp/a folder/é"]
        let encoded = try #require(Pasteboard.fileList(valid))
        #expect(Pasteboard.filePaths(in: encoded) == valid)
        for name in ["report\nnotes", "report\r\nnotes", "report\n/notes", "report\r"] {
            #expect(Pasteboard.fileList(valid + ["/tmp/\(name)"]) == nil)
        }
        for invalid in ["/tmp/report\nnotes", "/tmp/report\n\n/tmp/notes", "relative", ""] {
            #expect(Pasteboard.filePaths(in: invalid).isEmpty)
        }
    }
}
