import Foundation

/// How clips read in the list and the preview. Pure text, so the views stay dumb.
public enum Presentation {
    /// A row's text before the list cuts it to fit (it draws one line, truncated).
    public static let rowBytes = 200
    /// The preview shows at most this much of a clip.
    public static let previewBytes = 100_000

    /// One line for a list row: newlines shown as ⏎, cut at `max` bytes on a character boundary.
    /// Only the start is worked on, so a 1 MB clip costs what a short one does.
    public static func label(_ text: String, max: Int = rowBytes) -> String {
        let t = text.drop(while: \.isWhitespace)
        let head = prefix(t, bytes: max + 64)
        var one = String(head.reversed().drop(while: \.isWhitespace).reversed())
            // A line break and the indentation around it become one ⏎.
            .replacingOccurrences(of: "[ \t]*\r?\n\\s*", with: " ⏎ ", options: .regularExpression)
            .replacingOccurrences(of: "\t", with: " ")
        let cut = head.utf8.count < t.utf8.count && !t.dropFirst(head.count).allSatisfy(\.isWhitespace)
        if one.utf8.count > max {
            one = String(prefix(Substring(one), bytes: max))
            return one + "…"
        }
        return cut ? one + "…" : one
    }

    /// What a row says: the text, `Image W × H`, or the copied files' names.
    public static func title(_ c: Clip, _ flags: ClipFlags) -> String {
        switch c.kind {
        case .text: return c.text
        case .image: return firstLine(c.text)
        case .files: return c.text.split(separator: "\n").map { $0.split(separator: "/").last.map(String.init) ?? String($0) }
            .joined(separator: ", ")
        }
    }

    /// The line under the preview, such as `42 characters  ·  3 lines  ·  Pinned`.
    public static func info(_ c: Clip) -> String {
        let pin = c.pinned ? "  ·  Pinned" : ""
        switch c.kind {
        case .image: return "Image" + pin
        case .files:
            let n = c.text.split(separator: "\n").count
            return "\(n) file\(n == 1 ? "" : "s")\(pin)"
        case .text:
            let lines = c.text.utf8.lazy.filter { $0 == 10 }.count + 1
            let chars = c.text.count
            return "\(chars) character\(chars == 1 ? "" : "s")  ·  \(lines) line\(lines == 1 ? "" : "s")\(pin)"
        }
    }

    /// The text the preview shows: all of it, or the first `previewBytes` and an ellipsis.
    public static func preview(_ c: Clip) -> String {
        c.text.utf8.count <= previewBytes ? c.text : String(prefix(Substring(c.text), bytes: previewBytes)) + "\n…"
    }

    /// The text of several clips pasted at once: the text ones, in the order given, one per line.
    /// Only trailing line breaks go; tabs and spaces are data (an empty last column).
    public static func joined(_ ids: [UInt64], in h: History) -> String {
        ids.compactMap { h.find($0) }.filter { $0.kind == .text }
            .map { String($0.text.reversed().drop(while: \.isNewline).reversed()) }
            .joined(separator: "\n")
    }

    public static func firstLine(_ s: String) -> String {
        s.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
    }

    /// The longest start of `s` that fits in `bytes` UTF-8 bytes without splitting a character.
    static func prefix(_ s: Substring, bytes: Int) -> Substring {
        var used = 0
        var end = s.startIndex
        for ch in s {
            let n = ch.utf8.count
            if used + n > bytes { break }
            used += n
            end = s.index(after: end)
        }
        return s[..<end]
    }
}
