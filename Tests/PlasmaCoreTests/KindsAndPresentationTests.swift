import Testing
@testable import PlasmaCore

@Suite struct KindsTests {
    @Test func kindsDetected() {
        #expect(Kinds.isColor("#8B5CF6") && Kinds.isColor("#fff") && Kinds.isColor("rgb(1, 2, 3)"))
        #expect(!Kinds.isColor("#hashtag here") && !Kinds.isColor("#1234"))
    }

    @Test func colorFilterRequiresDrawableComponents() throws {
        let invalid = ["#xyz", "#+12", "#G0G0G0", "#00ff003z", "rgb(-5, 0, 0)", "rgb(256,0,0)",
                       "rgb(0,0,0,1)", "rgb(0,,1)", "rgb(1x,2,3)", "rgba(0,0,0)", "rgba(0,0,0,1.2)",
                       "rgba(0,0,0,-.2)", "rgba(0,0,0,nan)"]
        var h = History(), s = Search()
        for text in invalid {
            #expect(Kinds.color(text) == nil)
            h.add(text)
        }
        let valid = ["#f80", "#ff8800", "#ff880080", "rgba(255, 136, 0, .5)"]
        for text in valid { h.add(text) }
        let matches = s.find(Query("is:color"), in: h, today: 1).map { h.clips[$0].text }
        #expect(matches == Array(valid.reversed()))
        for text in valid {
            let c = try #require(Kinds.color(text))
            #expect(c.red == 1 && c.green == 136.0 / 255 && c.blue == 0)
            #expect(c.alpha == (text.hasPrefix("rgba") ? 0.5 : text.count == 9 ? 128.0 / 255 : 1))
        }
    }
}

@Suite struct PresentationTests {
    @Test func labelsAreOneShortLine() {
        #expect(Presentation.label("  a\nb  ", max: 40) == "a ⏎ b")
        #expect(Presentation.label("two\nlines\there") == "two ⏎ lines here")
        #expect(Presentation.label("func f() {\n    print(1)\r\n\n}") == "func f() { ⏎ print(1) ⏎ }")
        #expect(Presentation.label("abcdef", max: 3) == "abc…")
        #expect(Presentation.label("ééé", max: 3) == "é…")
        // A huge clip: only its start is worked on, and the cut still shows.
        let big = "first line\n" + String(repeating: "more text ", count: 100_000)
        #expect(Presentation.label(big, max: 20) == "first line ⏎ more …")
        #expect(Presentation.label("abc" + String(repeating: " ", count: 200) + "xyz", max: 10) == "abc…")
    }

    @Test func infoCountsCharactersAndLines() {
        #expect(Presentation.info(Clip(id: 1, text: "é\nb")) == "3 characters  ·  2 lines")
        #expect(Presentation.info(Clip(id: 1, text: "x", pinned: true)) == "1 character  ·  1 line  ·  Pinned")
        let big = Clip(id: 1, text: String(repeating: "a", count: Presentation.previewBytes + 10))
        #expect(Presentation.preview(big).utf8.count < Presentation.previewBytes + 10)
    }

    @Test func imageAndFileRowsSayWhatTheyHold() {
        var h = History()
        h.add("/Users/me/Report.pdf\n/Users/me/photo.jpg", kind: .files)
        h.add("Image 800 × 600\nab12.png", kind: .image)
        #expect(Presentation.title(h.clips[0], h.meta[0].flags) == "Image 800 × 600")
        #expect(Presentation.title(h.clips[1], h.meta[1].flags) == "Report.pdf, photo.jpg")
        #expect(h.meta[0].flags == .image && h.meta[1].flags == .files)
        #expect(Presentation.info(h.clips[1]) == "2 files" && Presentation.info(h.clips[0]) == "Image")
    }

    @Test func linkAndLineFlags() {
        var h = History()
        h.add("https://example.org")
        h.add("two\nlines\there")
        #expect(h.meta[0].flags == .lines && h.meta[1].flags == .link)
    }

    @Test func severalClipsPasteInPickedOrder() {
        var h = History()
        h.add("Ada Lovelace")
        h.add("Image 2 × 2\nab.png", kind: .image)
        h.add("ada@example.com\n")
        h.add("London")
        #expect(Presentation.joined([1, 2, 3, 4], in: h) == "Ada Lovelace\nada@example.com\nLondon")
        #expect(Presentation.joined([4, 1], in: h) == "London\nAda Lovelace")
        #expect(Presentation.joined([2, 99], in: h) == "")
        var t = History()
        t.add("a\t\n")
        t.add("b\t")
        #expect(Presentation.joined([1, 2], in: t) == "a\t\nb\t")
    }
}
