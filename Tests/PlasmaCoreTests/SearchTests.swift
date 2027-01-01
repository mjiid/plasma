import Foundation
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

    @Test func accentsAsCombiningMarksMatchToo() {
        var h = History()
        h.add("cafe\u{301} noir")
        #expect(find(h, "cafe noir").count == 1 && find(h, "café").count == 1)
    }

    @Test func unicodeFoldingMatchesExactTextAndTypedPrefixes() {
        for (original, alternate) in [
            ("Straße", "STRASSE"), ("Hà Nội", "ha noi"), ("Việt Nam", "viet nam"),
            ("oﬃce", "office"), ("aßΩ", "assω"), ("한국말", "한국말"),
        ] {
            var h = History()
            h.add(original)
            h.add("unrelated")
            for text in [original, alternate] {
                var narrowing = Search()
                for length in 1...text.count {
                    let q = String(text.prefix(length))
                    #expect(narrowing.find(Query(q), in: h, today: 1) == find(h, q))
                }
                #expect(find(h, text) == [1])
            }
        }
    }

    @Test func datesUseLocalMidnightsAcrossBothClockChanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        for (month, day, hours) in [(3, 9, 23), (11, 2, 25)] {
            let date = try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day)))
            let today = UInt64(date.timeIntervalSince1970)
            let yesterday = today - UInt64(hours * 3_600)
            let week = yesterday - 5 * 86_400
            let days = ClipDays(today: today, calendar: calendar)
            #expect(days.yesterday == yesterday)
            #expect(days.week == week)

            var h = History(), s = Search()
            h.add("outside", at: week - 1)
            h.add("first", at: week)
            h.add("before", at: yesterday - 1)
            h.add("start", at: yesterday)
            h.add("end", at: today - 1)
            h.add("today", at: today)
            func matches(_ query: String) -> [String] {
                s.find(Query(query), in: h, today: today, calendar: calendar).map { h.clips[$0].text }
            }
            #expect(matches("is:today") == ["today"])
            #expect(matches("is:yesterday") == ["end", "start"])
            #expect(matches("is:week") == ["today", "end", "start", "before", "first"])
        }
    }

    @Test func aCachedSearchIsntReusedForAnotherHistory() {
        var s = Search()
        _ = s.find(Query("a"), in: History(clips: [Clip(id: 1, text: "xx"), Clip(id: 2, text: "ab")], nextId: 3), today: 1)
        #expect(s.find(Query("ab"), in: History(clips: [Clip(id: 1, text: "ab")], nextId: 2), today: 1) == [0])
    }

    @Test func divergingHistoryCopiesInvalidateNarrowing() {
        var original = History()
        original.add("common")
        var a = original, b = original, empty = original
        a.add("xxx")
        b.add("abracadabra")
        empty.delete(1)
        var search = Search()
        #expect(search.find(Query("a"), in: a, today: 1).isEmpty)
        #expect(search.find(Query("ab"), in: b, today: 1) == [0])
        #expect(search.find(Query("abr"), in: empty, today: 1).isEmpty)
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
