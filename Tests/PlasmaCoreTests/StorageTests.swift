import Foundation
import Testing
@testable import PlasmaCore

@Suite struct StorageTests {
    func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("plasma-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @Test func savesLoadsAndKeepsUnreadableFilesAside() throws {
        let dir = try tempDir()
        let store = HistoryStore(dir: dir, sealer: PlainSealer())
        #expect(store.load().history == History())
        var h = History()
        h.add("saved clip")
        try store.save(h)
        #expect(store.load().history == h)
        try "{not json".write(to: store.snapshotURL, atomically: true, encoding: .utf8)
        #expect(store.load().history == History() && store.hasAside)
        try "{second}".write(to: store.snapshotURL, atomically: true, encoding: .utf8)
        _ = store.load()
        #expect(try String(contentsOf: dir.appendingPathComponent("history.json.unreadable"), encoding: .utf8) == "{not json")
        #expect(try String(contentsOf: dir.appendingPathComponent("history.json.unreadable.2"), encoding: .utf8) == "{second}")
    }

    @Test func loggedChangesSurviveRestartAndTornLastLineIsIgnored() throws {
        let dir = try tempDir()
        let store = HistoryStore(dir: dir, sealer: PlainSealer())
        var h = History()
        h.add("in the snapshot")
        try store.save(h)
        let ops: [Op] = [.add(id: 2, text: "logged one", app: "", at: 0, kind: .text), .pin(id: 1, on: true),
                         .add(id: 3, text: "logged two", app: "", at: 0, kind: .text)]
        for op in ops {
            h.apply(op)
            try store.record(op, in: h)
        }
        #expect(store.load().history == h)
        let log = ops.map { String(decoding: HistoryCoding.encode($0), as: UTF8.self) + "\n" }.joined()
        try (log + "{\"Add\":{\"id\":9,\"te").write(to: store.logURL, atomically: true, encoding: .utf8)
        #expect(store.load().history == h && store.load().intact)
        // A bad line with good ones after it isn't a torn append: the log is kept aside.
        try ("garbage\n" + log).write(to: store.logURL, atomically: true, encoding: .utf8)
        #expect(!store.load().intact)
        #expect(try String(contentsOf: dir.appendingPathComponent("history.log.unreadable"), encoding: .utf8).hasPrefix("garbage"))
        try store.save(h)
        #expect(try Data(contentsOf: store.logURL).isEmpty && store.load().history == h)
    }

    @Test func bulkDeletesAreLoggedOrSavedOnce() throws {
        let dir = try tempDir()
        let store = HistoryStore(dir: dir, sealer: PlainSealer())
        var h = History()
        for i in 0..<1_200 { h.add("clip \(i)") }
        try store.save(h)
        let few = h.clips.prefix(3).map(\.id)
        h.delete(Set(few))
        try store.record(few.map { .delete(id: $0) }, in: h)
        #expect(store.load().history == h && h.clips.count == 1_197)
        // More than the log holds: one save instead of hundreds of lines.
        let many = h.clips.prefix(HistoryStore.compactAt + 10).map(\.id)
        h.delete(Set(many))
        try store.record(many.map { .delete(id: $0) }, in: h)
        #expect(try Data(contentsOf: store.logURL).isEmpty && store.load().history == h)
        // Deleting many matches deleting one by one.
        var one = History(), bulk = History()
        for i in 0..<50 { one.add("t \(i % 40)"); bulk.add("t \(i % 40)") }
        let gone = Set(one.clips.enumerated().filter { $0.offset % 3 == 0 }.map(\.element.id))
        gone.forEach { one.delete($0) }
        bulk.delete(gone)
        #expect(one == bulk)
        bulk.add(bulk.clips[0].text)
        #expect(bulk.clips.count == one.clips.count)
        #expect(bulk.add(one.clips.last!.text + " again") && one.clips.count == bulk.clips.count - 1)
    }

    @Test func historyRoundTripsThroughJSON() {
        var h = History()
        h.add("line one\nline two")
        h.add("émoji ✨ \"quoted\"", app: "/Applications/Safari.app", at: 1_767_000_000)
        h.setPinned(h.clips[1].id, true)
        #expect(HistoryCoding.decode(HistoryCoding.encode(h)) == h)
        let ops: [Op] = [.add(id: 1, text: "a", app: "x", at: 2, kind: .image), .pin(id: 1, on: true), .delete(id: 1),
                         .restore(clip: Clip(id: 1, text: "a"), pos: 0), .clear(before: 7), .retext(id: 1, text: "b")]
        for op in ops { #expect(HistoryCoding.decodeOp(HistoryCoding.encode(op)) == op) }
    }

    @Test func readsWhatVersion017Wrote() {
        // A history and log lines exactly as Plasma 0.17 wrote them.
        let snapshot = #"{"next_id":14,"clips":[{"id":9,"text":"Wi-Fi password: Sunrise-Garden-2026","pinned":true,"app":"/System/Applications/Notes.app","at":1797629589,"kind":0},{"id":12,"text":"Image 1024 × 1024\nb7d726fac9155f65befe.png","pinned":false,"app":"/System/Applications/Preview.app","at":1798667000,"kind":1}]}"#
        let h = HistoryCoding.decode(Data(snapshot.utf8))
        #expect(h?.nextId == 14 && h?.clips.count == 2 && h?.clips[0].pinned == true && h?.clips[1].kind == .image)
        #expect(HistoryCoding.decodeOp(Data(#"{"Delete":{"id":15}}"#.utf8)) == .delete(id: 15))
        #expect(HistoryCoding.decodeOp(Data(#""Clear""#.utf8)) == .clear(before: .max))
    }

    @Test func snapshotJSONMatchesFoundation() throws {
        var h = History()
        for t in ["quote \" and \\ backslash", "tab\tnew\nline\u{1}ctl", "é réunion 🧪 مرحبا", "/a/b?c=d&e"] { h.add(t, app: "/Applications/X.app", at: 7) }
        h.setPinned(h.clips[1].id, true)
        let written = HistoryCoding.encode(h)
        // Foundation reads what Plasma writes, and Plasma reads it back unchanged.
        let doc = try #require(try JSONSerialization.jsonObject(with: written) as? [String: Any])
        #expect((doc["clips"] as? [[String: Any]])?.map { $0["text"] as? String } == h.clips.map(\.text))
        #expect(HistoryCoding.decode(written) == h)
        // Escapes Plasma doesn't write itself (as JSONEncoder or other tools may) read the same.
        let escaped = #"{"clips":[{"id":3,"text":"a\/b \u00e9\ud83e\uddea","pinned":null,"extra":[1,{"x":-2.5e3}],"at":5}],"next_id":9}"#
        let e = try #require(HistoryCoding.decode(Data(escaped.utf8)))
        #expect(e.nextId == 9 && e.clips.map(\.text) == ["a/b é🧪"] && e.clips[0].at == 5)
        // What the direct reader refuses still opens through Foundation.
        let fraction = #"{"next_id":2,"clips":[{"id":1,"text":"x","at":1.0}]}"#
        #expect(HistoryCoding.decode(Data(fraction.utf8))?.clips.count == 1)
    }

    @Test func opensTextSealedByVersion017() {
        // A log line Plasma 0.17 sealed with the test key "harness".
        let sealed = "PLS1:M5l9K/nK0HY5DofslDXO87Z/maNCkfWLTv6YUoCXm0KdYXf0LIoCXi4RkEMiey75MtgIwPC+Rp024RX/N0QYdBcLWua23FHB3n0islVX+pUxywes0gfdJbsr7sk0F1JNnDzRPHLo238csqieg924dFBLFHt6Tj9DQrX1xQNUV7U="
        let plain = AESSealer(passphrase: "harness").open(text: sealed)
        #expect(plain == #"{"Retext":{"id":12,"text":"Image 1024 × 1024\nb7d726fac9155f65befe.png\n"}}"#)
        #expect(AESSealer(passphrase: "other").open(text: sealed) == nil)
    }

    @Test func sealingRoundTripsAndDetectsTampering() throws {
        let s = AESSealer(passphrase: "t")
        let sealed = try #require(s.seal(text: "secret ✨"))
        #expect(sealed.hasPrefix("PLS1:") && s.open(text: sealed) == "secret ✨")
        var bytes = Data(base64Encoded: String(sealed.dropFirst(5)))!
        bytes[20] ^= 1
        #expect(s.open(text: "PLS1:" + bytes.base64EncodedString()) == nil)
        #expect(s.openFile(s.sealFile(Data([1, 2, 3]))!) == Data([1, 2, 3]))
    }

    /// A sealer that can't seal, as when the system has no random bytes to give.
    struct BrokenSealer: Sealer {
        func seal(_ data: Data) -> Data? { nil }
        func open(_ data: Data) -> Data? { data }
    }

    @Test func failedSealingWritesNothingInPlainText() throws {
        let dir = try tempDir()
        let store = HistoryStore(dir: dir, sealer: BrokenSealer())
        var h = History()
        h.add("a password")
        #expect(throws: (any Error).self) { try store.save(h) }
        #expect(throws: (any Error).self) { try store.record(.add(id: 1, text: "a password", app: "", at: 0, kind: .text), in: h) }
        #expect(!store.writeFile(Data([1, 2, 3]), to: store.imagesDir.appendingPathComponent("x.png")))
        let written = try FileManager.default.subpathsOfDirectory(atPath: dir.path)
            .compactMap { try? Data(contentsOf: dir.appendingPathComponent($0)) }
        #expect(!written.contains { String(decoding: $0, as: UTF8.self).contains("a password") })
    }

    @Test func aLogAlreadyInTheSnapshotIsNotReplayed() throws {
        // A crash after writing history.json but before emptying the log: the log is put back.
        let dir = try tempDir()
        let store = HistoryStore(dir: dir, sealer: PlainSealer())
        var h = History()
        h.add("before")
        try store.save(h)
        let ops: [Op] = [.clear(before: h.nextId), .add(id: h.nextId, text: "after the clear", app: "", at: 0, kind: .text)]
        for op in ops {
            h.apply(op)
            try store.record(op, in: h)
        }
        let log = try Data(contentsOf: store.logURL)
        try store.save(h)
        try log.write(to: store.logURL)
        #expect(store.load().history == h)
    }

    @Test func aStaleLogWithoutAddsKeepsLaterClips() throws {
        // Pins and a clear fill the log; the add after them saves in full, then the process dies
        // before the log is emptied. Replaying the old clear must not take the new clip.
        let dir = try tempDir()
        let store = HistoryStore(dir: dir, sealer: PlainSealer())
        var h = History()
        h.add("existing")
        try store.save(h)
        let ops: [Op] = [.pin(id: 1, on: true), .pin(id: 1, on: false), .clear(before: h.nextId)]
        for op in ops { h.apply(op); try store.record(op, in: h) }
        let log = try Data(contentsOf: store.logURL)
        h.apply(.add(id: h.nextId, text: "new", app: "", at: 0, kind: .text))
        try store.save(h)
        try log.write(to: store.logURL)
        #expect(store.load().history == h)
    }

    @Test func anOlderLogsUnchangedCopyDoesntShiftLaterIds() throws {
        // Older versions logged the path copied right after its file, which they ignored, under
        // the id the memo then took. The pin is the memo's.
        let dir = try tempDir()
        let store = HistoryStore(dir: dir, sealer: PlainSealer())
        let ops: [Op] = [.add(id: 1, text: "/a", app: "", at: 0, kind: .files), .add(id: 2, text: "/a", app: "", at: 0, kind: .text),
                         .add(id: 2, text: "memo", app: "", at: 0, kind: .text), .pin(id: 2, on: true)]
        try ops.map { String(decoding: HistoryCoding.encode($0), as: UTF8.self) + "\n" }.joined().write(to: store.logURL, atomically: true, encoding: .utf8)
        let h = store.load().history
        #expect(h.clips.map(\.text) == ["memo", "/a"] && h.find(2)?.text == "memo" && h.find(2)?.pinned == true)
    }

    @Test func anUnreadableLogIsNotTreatedAsEmpty() throws {
        let dir = try tempDir()
        let store = HistoryStore(dir: dir, sealer: PlainSealer())
        try "x\n".write(to: store.logURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: store.logURL.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.logURL.path) }
        let loaded = store.load()
        #expect(!loaded.intact && !loaded.safeToSave)
    }

    @Test func aDamagedLastLineThatWasCompleteIsKeptAside() throws {
        let dir = try tempDir()
        let store = HistoryStore(dir: dir, sealer: PlainSealer())
        let good = [Op.add(id: 1, text: "one", app: "", at: 0, kind: .text)].map { String(decoding: HistoryCoding.encode($0), as: UTF8.self) }[0]
        try (good + "\ngarbage\n").write(to: store.logURL, atomically: true, encoding: .utf8)
        #expect(!store.load().intact && store.hasAside)
        // Without its newline it's a torn append: dropped quietly.
        let other = try tempDir()
        let s2 = HistoryStore(dir: other, sealer: PlainSealer())
        try (good + "\ngarb").write(to: s2.logURL, atomically: true, encoding: .utf8)
        #expect(s2.load().intact && !s2.hasAside)
    }

    @Test func aSnapshotWithADamagedClipIsKeptAside() throws {
        let dir = try tempDir()
        let store = HistoryStore(dir: dir, sealer: PlainSealer())
        try #"{"next_id":3,"clips":[{"id":1,"text":"ok"},{"id":"bad","text":"Image\nx.png","kind":1}]}"#
            .write(to: store.snapshotURL, atomically: true, encoding: .utf8)
        let loaded = store.load()
        #expect(loaded.history.clips.map(\.text) == ["ok"] && !loaded.intact && store.hasAside)
    }

    @Test func aLogThatCantBeEmptiedIsNotAppendedTo() throws {
        let dir = try tempDir()
        let store = HistoryStore(dir: dir, sealer: PlainSealer())
        var h = History()
        h.add("first")
        try store.record(.add(id: 1, text: "first", app: "", at: 0, kind: .text), in: h)
        // A folder where the empty log would go: history.json is written, emptying the log fails.
        try FileManager.default.removeItem(at: store.logURL)
        try FileManager.default.createDirectory(at: store.logURL, withIntermediateDirectories: false)
        #expect(throws: (any Error).self) { try store.save(h) }
        try FileManager.default.removeItem(at: store.logURL)
        try "\(String(decoding: HistoryCoding.encode(Op.add(id: 1, text: "first", app: "", at: 0, kind: .text)), as: UTF8.self))\n"
            .write(to: store.logURL, atomically: true, encoding: .utf8)
        // The next change saves in full (and empties the log) instead of appending to the stale log.
        let op = Op.add(id: h.nextId, text: "newer", app: "", at: 0, kind: .text)
        h.apply(op)
        try store.record(op, in: h)
        #expect(try Data(contentsOf: store.logURL).isEmpty)
        #expect(store.load().history == h)
    }

    @Test func anUnreadableHistoryThatCantBeCopiedAsideIsNotSaved() throws {
        let dir = try tempDir()
        let store = HistoryStore(dir: dir, sealer: PlainSealer())
        try "{not json".write(to: store.snapshotURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path) }
        let loaded = store.load()
        #expect(!loaded.intact && !loaded.safeToSave)
    }

    @Test func goodLinesAfterABadOneAreStillReplayed() throws {
        let dir = try tempDir()
        let store = HistoryStore(dir: dir, sealer: PlainSealer())
        try store.save(History())
        let ops: [Op] = [.add(id: 1, text: "one", app: "", at: 0, kind: .text), .add(id: 2, text: "two", app: "", at: 0, kind: .text)]
        let lines = ops.map { String(decoding: HistoryCoding.encode($0), as: UTF8.self) }
        try (lines[0] + "\ngarbage\nmore garbage\n" + lines[1] + "\n").write(to: store.logURL, atomically: true, encoding: .utf8)
        let loaded = store.load()
        #expect(loaded.history.clips.map(\.text) == ["two", "one"] && !loaded.intact)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("history.log.unreadable.2").path))
    }

    @Test func keyFileIsMadeOnceAndReused() throws {
        let dir = try tempDir()
        guard case let .success(first) = KeyFile.open(in: dir), case let .success(second) = KeyFile.open(in: dir) else {
            Issue.record("no key"); return
        }
        #expect(second.open(text: first.seal(text: "x")!) == "x")
        let attrs = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(".key").path)
        #expect((attrs[.posixPermissions] as? Int) == 0o600)
        try Data([1, 2]).write(to: dir.appendingPathComponent(".key"))
        guard case .failure(.damaged) = KeyFile.open(in: dir) else { Issue.record("damaged key accepted"); return }
    }
}
