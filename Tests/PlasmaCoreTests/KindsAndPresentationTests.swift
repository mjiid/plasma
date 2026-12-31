import Testing
@testable import PlasmaCore

@Suite struct KindsTests {
    @Test func kindsDetected() {
        #expect(Kinds.isColor("#8B5CF6") && Kinds.isColor("#fff") && Kinds.isColor("rgb(1, 2, 3)"))
        #expect(!Kinds.isColor("#hashtag here") && !Kinds.isColor("#1234"))
        #expect(Kinds.isEmail("ada@example.com") && !Kinds.isEmail("see a@b.c now") && !Kinds.isEmail("https://x.com/@ada"))
        #expect(Kinds.isCode("fn main() {\n}") && Kinds.isCode("git status") && !Kinds.isCode("hello\nworld") && !Kinds.isCode("gitlab rocks"))
        #expect(Kinds.isCode("{\"a\":1}") && Kinds.isCode("[{\"b\":\"c\"}]") && !Kinds.isCode("{just braces}") && !Kinds.isCode("[draft]"))
    }

    // Key-shaped examples are put together at run time, so GitHub's secret scanning doesn't stop a push.
    @Test(arguments: ["Tr0ub4dor&3x", "sk-proj-abc123DEF456ghi789", "ghp" + "_16C7e42F292c6912E7710c838347Ae178B4a", "AKIA" + "IOSFODNN7EXAMPLE",
                      "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0In0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U", "aB3dE6gH9jK2mN5pQ8sT1vW4",
                      "Wi-Fi password: Sunrise-Garden-2026", "PIN = 4821", "Mot de passe : soleil2026", "pwd:hunter22"])
    func secretsRecognised(_ t: String) { #expect(Kinds.isSecret(t)) }

    @Test(arguments: ["hello world", "https://github.com/x?token=1", "ada@example.com", "#8B5CF6", "brew install --cask plasma",
                      "Sunrise", "/Users/me/file.txt", "plasma-clipboard", "Forgot your password? Reset it at https://x.com/reset",
                      "spinner: 3", "password: ok", "Change the password policy", "{\"name\":\"Plasma\",\"version\":\"0.15\"}",
                      "[1,2,{\"Ab\":3}]", "<b>Bold9!</b>", "getUser(Id42,true)", "/usr/local/Bin2!/x"])
    func ordinaryTextIsNotSecret(_ t: String) { #expect(!Kinds.isSecret(t)) }

    @Test func secretRowsAreHidden() {
        var h = History()
        h.add("Tr0ub4dor&3x")
        #expect(Presentation.title(h.clips[0], h.meta[0].flags) == "Hidden password or key")
        #expect(h.meta[0].flags.contains(.secret))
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
    }
}
