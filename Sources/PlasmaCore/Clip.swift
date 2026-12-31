/// One copy: text, an image or files.
public struct Clip: Equatable, Sendable {
    public enum Kind: UInt64, Sendable {
        case text = 0
        /// `text` is `Image W × H\nNAME.png`, then any text read from the image; the PNG is in `images/`.
        case image = 1
        /// `text` is the files' paths, one per line.
        case files = 2
    }

    /// Stable across edits to the list, so a row still finds its clip after the list was redrawn.
    public var id: UInt64
    public var text: String
    public var pinned = false
    /// Path of the app it was copied from ("" if unknown), for its icon and name.
    public var app = ""
    /// When it was copied, in Unix seconds (0 if unknown).
    public var at: UInt64 = 0
    public var kind = Kind.text

    public init(id: UInt64, text: String, pinned: Bool = false, app: String = "", at: UInt64 = 0, kind: Kind = .text) {
        self.id = id
        self.text = text
        self.pinned = pinned
        self.app = app
        self.at = at
        self.kind = kind
    }

    /// The PNG's file name for an image clip, "" for others.
    public var imageName: String { kind == .image ? Clip.pngName(text) : "" }

    /// The PNG's file name in an image clip's text: its second line.
    public static func pngName(_ text: String) -> String {
        let lines = text.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false)
        return lines.count > 1 ? String(lines[1]) : ""
    }

    /// Whether the text in an image has been looked for: a third line, even an empty one.
    public var imageRead: Bool { text.utf8.lazy.filter { $0 == 10 }.prefix(2).count == 2 }
}
