import Foundation

/// What search and the list need per clip, worked out once when the clip is added.
public struct ClipMeta: Sendable {
    /// Which byte classes occur in the text (see `Search.mask`): a clip lacking any of the query's
    /// classes can't contain it, so most clips are ruled out with one AND.
    let mask: UInt64
    let ascii: Bool
    public let flags: ClipFlags
    /// The clip's app, as a position in `History.apps`.
    let app: Int32

    init(_ clip: Clip, app: Int32) {
        var m: UInt64 = 0
        var ascii = true
        var prev: UInt8 = 0
        for b in clip.text.utf8 {
            m |= Search.bit(b)
            if b >= 0x80 {
                ascii = false
                // An accented letter also counts as its base letter: "école" can match "ecole".
                let l = Text.latinLetter(prev, b)
                if l != 0 { m |= Search.bit(l) }
            }
            prev = b
        }
        mask = m
        self.ascii = ascii
        flags = ClipFlags(clip)
        self.app = app
    }
}

/// The search box: words to match, plus `is:<kind>` filters (a prefix is enough when only one
/// filter starts with it: `is:im`) and `from:<app>`. Anything else, `is:foo` included, is searched
/// for as words.
public struct Query: Equatable, Sendable {
    public enum Filter: String, CaseIterable, Sendable {
        case image, file, link, color, text, pinned, today, yesterday, week
    }

    /// The words, lowercased and single-spaced.
    public var words = ""
    public var filters: [Filter] = []
    public var from = ""

    public init(_ input: String) {
        var words: [Substring] = []
        for w in input.split(separator: " ") {
            let lw = w.lowercased()
            let v = lw.dropFirst(3)
            let named = Filter.allCases.filter { $0.rawValue.hasPrefix(v) }
            if lw.hasPrefix("is:"), lw.count > 3, let f = Filter(rawValue: String(v)) ?? (named.count == 1 ? named[0] : nil) {
                filters.append(f)
            } else if lw.hasPrefix("from:"), lw.count > 5 {
                from = String(lw.dropFirst(5))
            } else {
                words.append(w)
            }
        }
        self.words = words.joined(separator: " ").lowercased()
    }
}

/// Finds clips matching a query. Keeps the last query's exact matches, so typing more letters
/// only re-checks those.
public struct Search: Sendable {
    /// Exact matches past which the typo-tolerant pass is skipped: the list shows at most this many.
    public static let looseUntil = 500
    /// How much of each clip the typo-tolerant pass looks at.
    static let looseBytes = 200
    /// Histories bigger than this are searched on all cores.
    static let parallelFrom = 8_192

    private var lastWords = ""
    private var lastVersion: UInt64 = .max
    private var lastExact: [Int] = []

    public init() {}

    /// Positions in `history.clips` that match: pinned first, each group newest first, then
    /// typo-tolerant matches ("gthb" finds github). `today` is local midnight, in Unix seconds.
    public mutating func find(_ query: Query, in history: History, today: UInt64) -> [Int] {
        let q = query.words
        let narrowed = history.version == lastVersion && !lastWords.isEmpty && q.hasPrefix(lastWords)
        let filtered = !query.filters.isEmpty || !query.from.isEmpty
        // Filters may leave few of the exact matches, so typo matches are then always looked for.
        let found = Search.match(q, in: history, within: narrowed ? lastExact : nil, loose: filtered)
        lastWords = q
        lastVersion = history.version
        lastExact = Array(found.positions.prefix(found.exact))
        if !filtered { return found.positions }
        // Each app is checked once, not once per clip.
        let appOK = query.from.isEmpty ? nil : history.apps.map { app in
            (app.split(separator: "/").last.map(String.init) ?? app).lowercased().contains(query.from)
        }
        return found.positions.filter { Search.passes(history.clips[$0], history.meta[$0], query, appOK: appOK, today: today) }
    }

    static func passes(_ c: Clip, _ m: ClipMeta, _ query: Query, appOK: [Bool]?, today: UInt64) -> Bool {
        if let appOK, !appOK[Int(m.app)] { return false }
        return query.filters.allSatisfy { f in
            switch f {
            case .image: return m.flags.contains(.image)
            case .file: return m.flags.contains(.files)
            case .link: return m.flags.contains(.link)
            case .color: return m.flags.contains(.color)
            case .text: return c.kind == .text
            case .pinned: return c.pinned
            case .today: return c.at >= today
            case .yesterday: return c.at >= today &- 86_400 && c.at < today
            case .week: return c.at >= today &- 6 * 86_400
            }
        }
    }

    /// Exact matches (`exact` of them) first, then typo-tolerant ones.
    struct Found {
        var positions: [Int]
        var exact: Int
    }

    static func match(_ q: String, in h: History, within: [Int]?, loose: Bool = false) -> Found {
        let n = h.clips.count
        let candidates = within ?? Array(0..<n)
        let raw = Array(q.utf8)
        let ascii = raw.allSatisfy { $0 < 0x80 }
        // Accents are optional both ways: "reunion" and "réunion" find each other.
        let needle = ascii ? raw : Array(q.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).utf8)
        let foldable = needle.allSatisfy { $0 < 0x80 }
        let qmask = foldable ? needle.reduce(UInt64(0)) { $0 | bit($1) } : bit(0x80)

        @Sendable func hit(_ i: Int) -> Bool {
            if needle.isEmpty { return true }
            let m = h.meta[i]
            guard m.mask & qmask == qmask else { return false }
            if foldable { return m.ascii ? Text.containsFolded(h.clips[i].text, needle) : Text.containsFoldedLatin(h.clips[i].text, needle) }
            // Scripts that don't fold to ASCII (Arabic, CJK…): only clips with non-ASCII text can match.
            return h.clips[i].text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }

        let hits = filter(candidates, hit)
        var isHit = [Bool](repeating: false, count: n)
        var pins: [Int] = [], rest: [Int] = []
        pins.reserveCapacity(hits.count)
        for i in hits where i < n {
            isHit[i] = true
            if h.clips[i].pinned { pins.append(i) } else { rest.append(i) }
        }
        var positions = pins + rest
        let exact = positions.count
        let wasHit = isHit
        // Typo matches go after the exact ones, so they'd never show once those fill the list.
        if foldable && needle.count >= 3 && !needle.contains(32) && (loose || exact < looseUntil) {
            positions += filter(Array(0..<n)) { !wasHit[$0] && inOrder(h.clips[$0].text, needle) }
        }
        return Found(positions: positions, exact: exact)
    }

    /// `items` that pass `test`, in order; spread over all cores for big histories.
    static func filter(_ items: [Int], _ test: @Sendable (Int) -> Bool) -> [Int] {
        guard items.count >= parallelFrom else { return items.filter(test) }
        let chunks = ProcessInfo.processInfo.activeProcessorCount * 2
        let size = (items.count + chunks - 1) / chunks
        var parts = [[Int]](repeating: [], count: chunks)
        parts.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: chunks) { c in
                let lo = c * size, hi = min(lo + size, items.count)
                guard lo < hi else { return }
                out[c] = items[lo..<hi].filter(test)
            }
        }
        return parts.flatMap { $0 }
    }

    /// Whether the letters of `q` (lowercase ASCII) appear in order, close together (within
    /// 2 × their count + 2 bytes), in the first `looseBytes` of `t`: "gthb" finds "GitHub" but not
    /// "go thru the backlog". Tries the first 8 starts only.
    static func inOrder(_ t: String, _ q: [UInt8]) -> Bool {
        var t = t
        return t.withUTF8 { all in
            let head = UnsafeBufferPointer(rebasing: all.prefix(looseBytes))
            let span = 2 * q.count + 2
            var from = 0
            for _ in 0..<8 {
                guard let start = head[from...].firstIndex(where: { Text.fold($0) == q[0] }) else { return false }
                var at = start + 1, ok = true
                for k in 1..<q.count {
                    guard let i = head[at...].firstIndex(where: { Text.fold($0) == q[k] }), i - start < span else { ok = false; break }
                    at = i + 1
                }
                if ok { return true }
                from = start + 1
            }
            return false
        }
    }

    /// The byte-class bit of `b` for `ClipMeta.mask`: letters (any case) and digits get their
    /// own bits, other ASCII share a few, and all non-ASCII bytes share the last.
    @inline(__always) static func bit(_ b: UInt8) -> UInt64 {
        let f = Text.fold(b)
        switch f {
        case 97...122: return 1 << UInt64(f - 97)
        case 48...57: return 1 << UInt64(26 + f - 48)
        case 0x80...: return 1 << 63
        default: return 1 << UInt64(36 + Int(f) % 27)
        }
    }
}
