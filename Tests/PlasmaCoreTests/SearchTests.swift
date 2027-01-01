import Testing
@testable import PlasmaCore

@Suite struct SearchTests {
    func find(_ h: History, _ q: String, today: UInt64 = 1) -> [Int] {
        var s = Search()
        return s.find(Query(q), in: h, today: today)
    }

    @Test func pinsFirstAndCaseIgnored() {
        var h = History()
        ["Hello World", "other", "hello again", "HELLO pinned"].forEach { h.add($0) }
        h.setPinned(h.clips[0].id, true)
        let found = find(h, "  hello ")
        #expect(found.map { h.clips[$0].text } == ["HELLO pinned", "hello again", "Hello World"])
        #expect(find(h, "").count == 4 && find(h, "nope").isEmpty)
        h.add("École Normale")
        #expect(find(h, "école").count == 1)
        // Accents are optional: plain letters find accented text too.
        h.add("réunion lundi")
        #expect(find(h, "réunion").count == 1)
    }

    @Test func accentsAreOptionalBothWays() {
        var h = History()
        ["École Normale", "réunion lundi", "Crème brûlée", "plain reunion notes", "مرحبا بالعالم", "naïve ÆON"].forEach { h.add($0) }
        let texts = { (q: String) in Set(self.find(h, q).map { h.clips[$0].text }) }
        #expect(texts("ecole") == ["École Normale"])
        #expect(texts("ÉCOLE") == ["École Normale"])
        #expect(texts("reunion") == ["réunion lundi", "plain reunion notes"])
        #expect(texts("réunion") == ["réunion lundi", "plain reunion notes"])
        #expect(texts("creme brulee") == ["Crème brûlée"])
        #expect(texts("naive") == ["naïve ÆON"])
        #expect(texts("مرحبا") == ["مرحبا بالعالم"])
        #expect(texts("zzz").isEmpty)
    }

    @Test func accentedSearchNarrowsLikeAFullSearch() {
        var h = History()
        for i in 0..<(Search.parallelFrom + 100) { h.add(i % 3 == 0 ? "École numéro \(i)" : i % 3 == 1 ? "ecole \(i)" : "autre \(i)") }
        var narrowing = Search()
        for q in ["é", "éc", "éco", "écol", "école", "école n"] {
            #expect(narrowing.find(Query(q), in: h, today: 1) == find(h, q))
        }
        #expect(find(h, "école").count == h.clips.filter { !$0.text.hasPrefix("autre") }.count)
    }

    @Test func fromFilterChecksEachAppOnce() {
        var h = History()
        h.add("a", app: "/Applications/Safari.app")
        h.add("b", app: "/Applications/Notes.app")
        h.add("c", app: "/Applications/Safari.app")
        h.delete(h.clips[0].id)
        h.add("d", app: "/System/Applications/Mail.app")
        #expect(find(h, "from:saf").map { h.clips[$0].text } == ["a"])
        #expect(find(h, "from:mail").map { h.clips[$0].text } == ["d"])
    }

    @Test func looseMatchesFindTyposAfterExactOnes() {
        var h = History()
        ["https://github.com/anomalyco", "go thru the backlog", "nothing here"].forEach { h.add($0) }
        #expect(Search.inOrder("GitHub", Array("gthb".utf8)) && !Search.inOrder("hub", Array("gthb".utf8)))
        let found = find(h, "gthb")
        #expect(found.count == 1 && h.clips[found[0]].text == "https://github.com/anomalyco")
        #expect(Search.inOrder("go to github", Array("gthb".utf8)) && !Search.inOrder("go thru the backlog", Array("gthb".utf8)))
        #expect(find(h, "github").count == 1)
        #expect(find(h, "gh").isEmpty)
    }

    @Test func filtersDontHideTypoMatches() {
        var h = History()
        h.add("GitHub", app: "/Applications/Safari.app")
        for i in 0..<Search.looseUntil { h.add("gthb \(i)", app: "/System/Applications/Notes.app") }
        #expect(find(h, "gthb from:safari").map { h.clips[$0].text } == ["GitHub"])
    }

    @Test func narrowingFindsTheSameAsAFullSearch() {
        var h = History()
        ["Hello World", "help me", "github hello", "other", "HELLO pinned", "hel-lo"].forEach { h.add($0) }
        h.setPinned(h.clips[1].id, true)
        var narrowing = Search()
        _ = narrowing.find(Query("he"), in: h, today: 1)
        for q in ["hel", "hello", "hello w", "helo"] {
            #expect(narrowing.find(Query(q), in: h, today: 1) == find(h, q))
        }
    }

    @Test func bigHistoriesSearchedInParallelMatchASerialScan() {
        var h = History()
        for i in 0..<(Search.parallelFrom + 500) { h.add("clip number \(i) \(i % 7 == 0 ? "needle" : "hay")") }
        let found = find(h, "needle")
        let expected = h.clips.indices.filter { h.clips[$0].text.contains("needle") }
        #expect(found == expected)
    }

    @Test func filtersNarrowByKindAppAndDay() {
        var h = History()
        let today: UInt64 = 1_767_000_000
        h.add("old note", app: "/System/Applications/Notes.app", at: today - 3 * 86_400)
        h.add("https://github.com", app: "/Applications/Safari.app", at: today - 3_600)
        h.add("Image 2 × 2\nab.png", app: "/Applications/Safari.app", at: today + 60, kind: .image)
        h.add("#8B5CF6", app: "/Applications/Figma.app", at: today + 120)
        #expect(find(h, "is:image", today: today).count == 1 && find(h, "is:col", today: today).count == 1)
        #expect(find(h, "from:safari", today: today).count == 2 && find(h, "github from:safari", today: today).count == 1)
        #expect(find(h, "is:today", today: today).count == 2 && find(h, "is:yesterday", today: today).count == 1)
        #expect(find(h, "is:week", today: today).count == 4)
        #expect(find(h, "is:link from:notes", today: today).isEmpty && find(h, "", today: today).count == 4)
    }

    @Test func imageFoundByTheTextInIt() {
        var h = History()
        h.add("Image 800 × 600\nab12.png\nInvoice #4821\nTotal due: 120 EUR", kind: .image)
        h.add("hello")
        #expect(h.clips[1].imageName == "ab12.png")
        #expect(Presentation.title(h.clips[1], h.meta[1].flags) == "Image 800 × 600")
        let found = find(h, "invoice")
        #expect(found.count == 1 && h.clips[found[0]].kind == .image)
        #expect(find(h, "is:image total due").count == 1)
    }

    @Test func onlyKnownFiltersFilter() {
        #expect(Query("is:im cat").filters == [.image] && Query("is:im cat").words == "cat")
        #expect(Query("is:today").filters == [.today])
        // Unknown or ambiguous (text, today) filters are searched for as words, not dropped.
        #expect(Query("is:foo bar").filters.isEmpty && Query("is:foo bar").words == "is:foo bar")
        #expect(Query("is:t").filters.isEmpty && Query("is:t").words == "is:t")
    }
}
