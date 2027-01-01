import Foundation

/// Byte-level text helpers for search.
enum Text {
    @inline(__always) static func fold(_ b: UInt8) -> UInt8 { b &- 65 < 26 ? b | 0x20 : b }

    /// `text` without case or accents, in one canonical form: how both queries and clips are
    /// compared. Answers `text` itself when nothing changes.
    static func folded(_ text: String) -> String {
        let result = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .precomposedStringWithCanonicalMapping
        return result.utf8.elementsEqual(text.utf8) ? text : result
    }

    /// `s` without leading and trailing whitespace and newlines.
    static func trimmed(_ s: String) -> String {
        var sub = Substring(s)
        while let f = sub.first, f.isWhitespace { sub.removeFirst() }
        while let l = sub.last, l.isWhitespace { sub.removeLast() }
        return sub.startIndex == s.startIndex && sub.endIndex == s.endIndex ? s : String(sub)
    }

    static func firstIndex(of n: UnsafeBufferPointer<UInt8>, in h: UnsafeBufferPointer<UInt8>, from: Int) -> Int? {
        let m = n.count
        guard m > 0 else { return from <= h.count ? from : nil }
        guard h.count >= m, from <= h.count - m else { return nil }
        let first = n[0]
        let upper = first &- 97 < 26 ? first & ~0x20 : first
        var i = from
        let last = h.count - m
        while i <= last {
            let b = h[i]
            if b == first || b == upper {
                var k = 1
                while k < m && fold(h[i + k]) == n[k] { k += 1 }
                if k == m { return i }
            }
            i += 1
        }
        return nil
    }

    /// Whether the folded `needle` is in `text`, ignoring the ASCII case left in it.
    static func containsFolded(_ text: String, _ needle: [UInt8]) -> Bool {
        var text = text
        return text.withUTF8 { h in needle.withUnsafeBufferPointer { firstIndex(of: $0, in: h, from: 0) != nil } }
    }
}
