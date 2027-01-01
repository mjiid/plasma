import Foundation
import Testing
@testable import PlasmaCore

@Suite struct HistoryTests {
    @Test func newCopyGoesOnTopAndRepeatMovesUp() {
        var h = History()
        let added = ["one", "two", "three", "three", "one", "   ", ""].map { h.add($0) }
        #expect(added == [true, true, true, true, true, false, false])
        #expect(h.clips.map(\.text) == ["one", "three", "two"])
    }

    @Test func undoAfterCopyingAgainKeepsOneClip() {
        var h = History()
        h.add("x")
        let gone = h.clips[0]
        h.delete(gone.id)
        h.add("x")
        h.restore(gone, at: 0)
        #expect(h.clips.map(\.text) == ["x"])
    }

    @Test func copyingAnImageAgainKeepsItsReadText() {
        var h = History()
        h.add("Image 10 × 20\na.png\nread text", kind: .image)
        h.add("Image 10 × 20\na.png", kind: .image)
        #expect(h.clips.count == 1 && h.clips[0].text == "Image 10 × 20\na.png\nread text" && h.clips[0].id == 2)
    }

    @Test func aRestoredClipsIdIsNotGivenOutAgain() {
        var h = History()
        h.restore(Clip(id: 1, text: "recovered"), at: 0)
        h.add("new")
        #expect(Set(h.clips.map(\.id)).count == 2)
    }

    @Test func copyingTheNewestAgainRefreshesItsTime() {
        var h = History()
        h.add("x", at: 1)
        h.add("x", at: 2)
        #expect(h.clips.count == 1 && h.clips[0].at == 2)
    }

    @Test func aClearSparesLaterClips() {
        var h = History()
        h.add("old")
        let before = h.nextId
        h.add("new")
        h.clear(before: before)
        #expect(h.clips.map(\.text) == ["new"])
    }

    @Test func pinsSurviveRecopyAndClear() {
        var h = History()
        h.add("keep me")
        h.add("other")
        h.setPinned(h.clips[1].id, true)
        h.add("keep me")
        #expect(h.clips[0].pinned)
        h.clear()
        #expect(h.clips.map(\.text) == ["keep me"])
    }

    @Test func replayRebuildsAndReplayingTwiceChangesNothing() {
        let ops: [Op] = [.add(id: 1, text: "a", app: "", at: 0, kind: .text), .add(id: 2, text: "b", app: "", at: 0, kind: .text),
                         .pin(id: 1, on: true), .add(id: 3, text: "c", app: "", at: 0, kind: .text), .delete(id: 2),
                         .add(id: 4, text: "d", app: "", at: 0, kind: .text), .clear(before: 5)]
        var h = History()
        ops.forEach { h.apply($0) }
        #expect(h.clips.count == 1 && h.clips[0].text == "a" && h.clips[0].pinned && h.nextId == 5)
        var again = h
        ops.forEach { again.apply($0) }
        #expect(again == h)
    }

    @Test func deleteAndFindGoById() {
        var h = History()
        h.add("a")
        h.add("b")
        let id = h.clips[1].id
        #expect(h.find(id) != nil)
        h.delete(id)
        #expect(h.find(id) == nil && h.clips.count == 1)
    }

    @Test func imageClipsNameTheirPNG() {
        var h = History()
        h.add("Image 800 × 600\nab12.png", kind: .image)
        h.add("/Users/me/a.pdf\n/Users/me/b.png", kind: .files)
        h.add("plain")
        #expect(h.clips[2].imageName == "ab12.png" && h.clips[0].imageName == "")
        h.apply(.add(id: 4, text: "Image 1 × 1\ncd34.png", app: "", at: 0, kind: .image))
        #expect(h.clips[0].kind == .image && h.clips[0].imageName == "cd34.png")
    }

    @Test func deletedClipComesBackWhereItWas() {
        var h = History()
        ["a", "b", "c"].forEach { h.add($0) }
        let gone = h.clips[1]
        h.delete(gone.id)
        h.restore(gone, at: 1)
        #expect(h.clips.count == 3 && h.clips[1].text == "b")
        h.restore(gone, at: 0)
        #expect(h.clips.count == 3)
        var r = History()
        [Op.add(id: 1, text: "x", app: "", at: 0, kind: .text), .add(id: 2, text: "y", app: "", at: 0, kind: .text),
         .delete(id: 1), .restore(clip: Clip(id: 1, text: "x"), pos: 1)].forEach { r.apply($0) }
        #expect(r.clips.count == 2 && r.clips[1].text == "x" && r.nextId == 3)
    }

    @Test func expiredAreOldUnpinnedWithKnownTime() {
        var h = History()
        h.add("old", at: 100)
        h.add("old pinned", at: 100)
        h.setPinned(h.clips[0].id, true)
        h.add("timeless")
        h.add("new", at: 900)
        let gone = h.expired(before: 500)
        #expect(gone.count == 1 && h.find(gone[0])?.text == "old")
    }

    @Test func textReadFromImageReplacesItsText() {
        var h = History()
        h.add("Image 900 × 500\ninv1.png", at: 7, kind: .image)
        #expect(!h.clips[0].imageRead)
        let id = h.clips[0].id
        let op = Op.retext(id: id, text: "Image 900 × 500\ninv1.png\nInvoice #4821")
        h.apply(op)
        #expect(h.clips[0].imageRead && h.clips[0].imageName == "inv1.png")
        var s = Search()
        #expect(s.find(Query("invoice"), in: h, today: 1).count == 1)
        #expect(h.image(named: "inv1.png")?.id == id && h.image(named: "inv1.png")?.at == 7)
        var r = History()
        r.apply(.add(id: id, text: "Image 900 × 500\ninv1.png", app: "", at: 7, kind: .image))
        r.apply(op)
        #expect(r.clips[0].text == h.clips[0].text)
        // An image with no text in it is marked read, so it isn't read again.
        var e = History()
        e.add("Image 2 × 2\nblank.png\n", kind: .image)
        #expect(e.clips[0].imageRead && e.clips[0].imageName == "blank.png")
    }

    @Test func aFileAndItsPathAsTextAreTwoClips() {
        var h = History()
        h.add("/Users/me/a.pdf", kind: .files)
        h.add("/Users/me/a.pdf")
        #expect(h.clips.map(\.kind) == [.text, .files])
        // The same file copied again moves its own clip up; the text one stays.
        h.add("/Users/me/a.pdf", kind: .files)
        #expect(h.clips.map(\.kind) == [.files, .text])
    }
}
