import Foundation

/// Byte-level text helpers. Search works on UTF-8 bytes with ASCII case folding, which is exact
/// for ASCII queries and needs no lowercased copy of any clip.
enum Text {
    @inline(__always) static func fold(_ b: UInt8) -> UInt8 { b &- 65 < 26 ? b | 0x20 : b }
    @inline(__always) static func isASCIILetter(_ b: UInt8) -> Bool { (b | 0x20) &- 97 < 26 }

    /// `s` without leading and trailing whitespace and newlines.
    static func trimmed(_ s: String) -> String {
        var sub = Substring(s)
        while let f = sub.first, f.isWhitespace { sub.removeFirst() }
        while let l = sub.last, l.isWhitespace { sub.removeLast() }
        return sub.startIndex == s.startIndex && sub.endIndex == s.endIndex ? s : String(sub)
    }

    /// Whether `needle` is in `text`, byte for byte.
    static func has(_ text: String, _ needle: String) -> Bool {
        var text = text, needle = needle
        return text.withUTF8 { h in needle.withUTF8 { n in n.isEmpty || memmem(h.baseAddress, h.count, n.baseAddress, n.count) != nil } }
    }

    /// U+00C0…U+017F folded to one lowercase ASCII letter, or 0 (æ, ß, ×, ł…).
    static let latinFold: [UInt8] = (0xC0...0x17F).map { v in
        let s = String(Character(Unicode.Scalar(v)!)).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let b = Array(s.utf8)
        return b.count == 1 && isASCIILetter(b[0]) ? b[0] | 0x20 : 0
    }

    /// The base letter of the two-byte UTF-8 sequence `lead next` if it's an accented Latin
    /// letter ("é" → "e"), else 0.
    @inline(__always) static func latinLetter(_ lead: UInt8, _ next: UInt8) -> UInt8 {
        guard lead &- 0xC3 < 3, next & 0xC0 == 0x80 else { return 0 }
        return latinFold[((Int(lead) & 0x1F) << 6 | Int(next) & 0x3F) - 0xC0]
    }

    /// Whether `needle` (lowercase ASCII) is in `text`, ignoring case and Latin accents:
    /// "ecole" finds "École", with its accent in one character or as a combining mark after the
    /// letter. Folds as it reads, so no copy of `text` is made.
    static func containsFoldedLatin(_ text: String, _ needle: [UInt8]) -> Bool {
        guard let first = needle.first else { return true }
        var text = text
        return text.withUTF8 { h in
            needle.withUnsafeBufferPointer { n in
                var i = 0
                while i < h.count {
                    let (c, width) = foldedAt(h, i)
                    if c == first {
                        var j = i + width, k = 1
                        while k < n.count, j < h.count {
                            if isCombiningMark(h, j) { j += 2; continue }
                            let (d, w) = foldedAt(h, j)
                            guard d == n[k] else { break }
                            j += w
                            k += 1
                        }
                        if k == n.count { return true }
                    }
                    i += width
                }
                return false
            }
        }
    }

    /// Whether a combining accent (U+0300…U+036F, UTF-8 CC 80…CD AF) starts at `i`.
    @inline(__always) private static func isCombiningMark(_ h: UnsafeBufferPointer<UInt8>, _ i: Int) -> Bool {
        guard i + 1 < h.count else { return false }
        return h[i] == 0xCC && h[i + 1] >= 0x80 || h[i] == 0xCD && h[i + 1] &- 0x80 < 0x30
    }

    /// The byte at `i` folded (ASCII case, or an accented Latin letter to its base letter) and how
    /// many bytes it took.
    @inline(__always) private static func foldedAt(_ h: UnsafeBufferPointer<UInt8>, _ i: Int) -> (UInt8, Int) {
        let b = h[i]
        if b >= 0xC3, i + 1 < h.count {
            let l = latinLetter(b, h[i + 1])
            if l != 0 { return (l, 2) }
        }
        return (fold(b), 1)
    }

    /// Where `needle` (already lowercase ASCII) starts in `hay` at or after `from`, ignoring ASCII case.
    static func firstIndex(of needle: [UInt8], in hay: [UInt8], from: Int) -> Int? {
        hay.withUnsafeBufferPointer { h in
            needle.withUnsafeBufferPointer { n in firstIndex(of: n, in: h, from: from) }
        }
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

    /// Whether `needle` (lowercase ASCII) is in `text`, ignoring ASCII case. No copy of `text`.
    static func containsFolded(_ text: String, _ needle: [UInt8]) -> Bool {
        var text = text
        return text.withUTF8 { h in needle.withUnsafeBufferPointer { firstIndex(of: $0, in: h, from: 0) != nil } }
    }
}
