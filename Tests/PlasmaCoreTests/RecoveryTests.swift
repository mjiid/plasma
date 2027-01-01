import Foundation
import Testing
@testable import PlasmaCore

extension StorageTests {
    @Test func version100LastRepeatKeepsTheOriginalID() throws {
        // Encrypted by v1.0.0 with the harness key. The newest clip ("example", ID 1)
        // was copied a second time, then either deleted or pinned before quitting.
        let snapshot = "PLS1:RsQoRq4gdjKaKinf7NtMqiA1ba7NGGfX3Rr4/iykBEK7jvkjS+wGDLPBlZfann55axGaGerp/gxQi2GvO4bMgo98v0utJ3piAsffHXrbqGttemkJpQySoyqtQm+xJwhB6bdCGCGZnuJFlZIimPkuzdtktIDNxVVTebDJNrm16PQlbzChS8cPgGBgmEAbaNIi"
        let repeatCopy = "PLS1:YRsyFP+tfjPpQJZ7UGD/cRe6EhkuB5TGrQVpdzA/37TIFaw/QaIxukQPhXbJuvkzkNPKfoq35zJgJmpHdwQZT3nVPweRe8U2suUNFghaOzjmuIU6w0B/OKyncs3tZ7hcc7lLuPj4b97Z/t9t8BRNAQ=="
        let delete = "PLS1:xl+VaZt2o7yyuSA07MmQ+WeRL5R99u1KUTAiemyGEI933caMM6qqJwTjC/VAVXrKir4ZeZqWe8QWVyWQ8nrjcL2Vtl2zcMB2TnEuCEtXwvg="
        let pin = "PLS1:pDWhaPHCwrxI8dvBUZDJGyRJdbVKNtT925tuvtUzwc4hhdmFQMxWe9D2Kn+ueU6E/cUpOkBfALw4C1CGjXTgQdljPgb2pBNZ+Z/AQTQCAr8="
        for action in [delete, pin] {
            let dir = try tempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = HistoryStore(dir: dir, sealer: AESSealer(passphrase: "harness"))
            try Data(snapshot.utf8).write(to: store.snapshotURL)
            try Data((repeatCopy + "\n" + action + "\n").utf8).write(to: store.logURL)
            let loaded = store.load()
            let expected = History(clips: action == pin ? [Clip(id: 1, text: "example", pinned: true, app: "A", at: 100)] : [], nextId: 2)
            #expect(loaded.intact && loaded.history == expected)
            try store.save(loaded.history)
            #expect(store.load().history == expected)
        }
    }

    @Test func oldFileThenPathAndNewGenuineRepeats() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(dir: dir, sealer: PlainSealer())
        var h = History()
        h.add("/a", at: 1, kind: .files)
        try store.save(h)
        try Data(#"{"Add":{"id":2,"text":"/a","kind":0}}"#.utf8).write(to: store.logURL)
        #expect(store.load().history == h)
        try store.save(h)
        for time: UInt64 in [2, 3] {
            let add = Op.add(id: h.nextId, text: "/a", app: "", at: time, kind: .text)
            h.apply(add)
            try store.record(add, in: h)
            #expect(store.load().history == h)
        }
        #expect(h.clips.map(\.kind) == [.text, .files] && h.clips[0].at == 3)
        try store.save(h)
        #expect(store.load().history == h)
    }

    @Test func staleClearCannotDeleteALaterUnpinnedClipAndSuffixStillReplays() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(dir: dir, sealer: AESSealer(passphrase: "harness"))
        var h = History()
        h.add("survivor")
        h.setPinned(1, true)
        h.add("removed")
        try store.save(h)
        for op: Op in [.clear(before: h.nextId), .pin(id: 1, on: false)] {
            h.apply(op)
            try store.record(op, in: h)
        }
        let stale = try Data(contentsOf: store.logURL)
        try store.save(h)
        try stale.write(to: store.logURL)
        #expect(store.load().history == h)
        let fresh = Op.add(id: h.nextId, text: "new", app: "", at: 0, kind: .text)
        h.apply(fresh)
        try store.record(fresh, in: h)
        let reopened = HistoryStore(dir: dir, sealer: store.sealer)
        #expect(reopened.load().history == h)
        try reopened.save(h)
        #expect(reopened.load().history == h)
    }

    @Test func staleUndoCannotResurrectADeleteAtCompaction() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(dir: dir, sealer: PlainSealer())
        var h = History()
        h.add("deleted")
        let clip = h.clips[0]
        try store.save(h)
        var ops = (0..<(HistoryStore.compactAt - 2)).map { Op.pin(id: 1, on: $0.isMultiple(of: 2)) }
        ops += [.delete(id: 1), .restore(clip: clip, pos: 0)]
        for op in ops { h.apply(op); try store.record(op, in: h) }
        let stale = try Data(contentsOf: store.logURL)
        h.delete(1)
        try store.record([.delete(id: 1)], in: h)
        #expect(try Data(contentsOf: store.logURL).isEmpty)
        try stale.write(to: store.logURL)
        #expect(store.load().history == h && h.clips.isEmpty)
    }

    @Test func sameEditInANewLogStillApplies() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(dir: dir, sealer: AESSealer(passphrase: "harness"))
        var h = History()
        h.add("now unpinned")
        let pin = Op.pin(id: 1, on: true)
        h.apply(pin)
        try store.record(pin, in: h)
        h.setPinned(1, false)
        try store.save(h)
        h.apply(pin)
        try store.record(pin, in: h)
        #expect(store.load().history == h)
    }

    @Test func invalidUTF8IsIsolatedToItsOwnLine() throws {
        for position in 0...3 {
            let dir = try tempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = HistoryStore(dir: dir, sealer: AESSealer(passphrase: "harness"))
            var h = History()
            h.add("remove")
            try store.save(h)
            for op: Op in [.delete(id: 1), .add(id: 2, text: "keep", app: "", at: 1, kind: .text)] {
                h.apply(op)
                try store.record(op, in: h)
            }
            let bytes = try Data(contentsOf: store.logURL)
            var lines = bytes.split(separator: UInt8(10)).map { $0 + Data([10]) }
            let torn = position == 3
            lines.insert(torn ? Data([0xff]) : Data([0xff, 10]), at: min(position, 2))
            let damaged = lines.reduce(Data(), +)
            try damaged.write(to: store.logURL)
            let loaded = store.load()
            #expect(loaded.history == h && loaded.safeToSave)
            #expect(loaded.intact == torn && store.hasAside != torn)
            if !torn {
                #expect(try Data(contentsOf: store.logURL.appendingPathExtension("unreadable")) == damaged)
            }
            try store.save(loaded.history)
            #expect(store.load().history == h)
        }
    }

    @Test func damagedNumbersAreKeptAsideWithoutLosingGoodRows() throws {
        for n in ["-1", "1.25", "true", "18446744073709551615", "18446744073709551616"] {
            let dir = try tempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = HistoryStore(dir: dir, sealer: PlainSealer())
            let snapshot = #"{"next_id":\#(n),"clips":[{"id":1,"text":"good"},{"id":\#(n),"text":"bad"}]}"#
            try Data(snapshot.utf8).write(to: store.snapshotURL)
            let log = #"{"Restore":{"clip":{"id":2,"text":"bad"},"pos":\#(n)}}"# + "\n"
                + #"{"Add":{"id":\#(n),"text":"bad"}}"# + "\n"
                + #"{"Pin":{"id":1,"on":true}}"# + "\n"
            try Data(log.utf8).write(to: store.logURL)
            let loaded = store.load()
            #expect(!loaded.intact && loaded.safeToSave)
            #expect(loaded.history.clips == [Clip(id: 1, text: "good", pinned: true)])
            #expect(loaded.history.nextId == 2)
            for url in [store.snapshotURL, store.logURL] {
                #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("unreadable").path))
            }
        }
    }
}
