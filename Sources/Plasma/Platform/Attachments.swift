import AppKit
import CommonCrypto
import PlasmaCore

/// What's saved beside the history in `images/`, encrypted like it: each image clip's PNG, and
/// the formatting a text clip was copied with.
@MainActor
final class Attachments {
    private let store: HistoryStore
    private let tempDirectory: URL
    private var quickLookCopy: URL?
    private var thumbnails: [String: NSImage] = [:]
    /// The last preview made (typing redraws the same selected image often), and the one being made.
    private var preview: (name: String, pixels: CGFloat, value: Preview)?
    private var decoding: (name: String, pixels: CGFloat, request: UUID)?
    private let decoder = DispatchQueue(label: "plasma.preview", qos: .userInitiated)

    enum Preview {
        case loading, unreadable
        case image(NSImage)
    }

    init(store: HistoryStore, tempDirectory: URL = Attachments.tempDir) {
        self.store = store
        self.tempDirectory = tempDirectory
    }

    private var dir: URL { store.imagesDir }

    func url(ofImage name: String) -> URL { dir.appendingPathComponent((name as NSString).lastPathComponent) }

    // MARK: images

    /// Saves a copied image as `<hash>.png` (a repeat copy reuses the file, or repairs it if it
    /// can't be read) and answers the clip text, `Image W × H\nNAME.png`.
    func saveImage(_ image: Pasteboard.Image) -> String? {
        let name = Attachments.hash(image.png) + ".png"
        // A damaged file can still be readable as legacy, unencrypted bytes.
        if png(named: name) != image.png {
            guard store.writeFile(image.png, to: url(ofImage: name)) else { return nil }
            invalidateImage(name)
        }
        return "Image \(image.width) × \(image.height)\n\(name)"
    }

    private func invalidateImage(_ name: String) {
        thumbnails[name] = nil
        if preview?.name == name { preview = nil }
        if decoding?.name == name { decoding = nil }
        if quickLookCopy?.lastPathComponent == name { endQuickLook() }
    }

    /// Reads and decrypts the PNG when called, on any thread: for reading its text in the background.
    func loader(forImage name: String) -> @Sendable () -> Data? {
        let url = url(ofImage: name), sealer = store.sealer
        return { (try? Data(contentsOf: url)).flatMap(sealer.openFile) }
    }

    func png(named name: String) -> Data? { name.isEmpty ? nil : store.readFile(url(ofImage: name)) }

    func fileSize(ofImage name: String) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url(ofImage: name).path)[.size] as? Int) ?? 0
    }

    /// The image at most `pixels` on its longest side, for the preview. Decoded in the background:
    /// `.loading` until then, and `ready` is called once it's done.
    func preview(named name: String, pixels: CGFloat, ready: @escaping @MainActor () -> Void) -> Preview {
        if let preview, preview.name == name, preview.pixels == pixels { return preview.value }
        if let decoding, decoding.name == name, decoding.pixels == pixels { return .loading }
        let request = UUID()
        decoding = (name, pixels, request)
        let load = loader(forImage: name)
        decoder.async {
            let cg = load().flatMap { Attachments.decode($0, pixels: pixels) }
            Task { @MainActor in
                // A repair can start another decode with the very same name and size.
                guard self.decoding?.request == request else { return }
                self.decoding = nil
                self.preview = (name, pixels, cg.map { .image(NSImage(cgImage: $0, size: .zero)) } ?? .unreadable)
                ready()
            }
        }
        return .loading
    }

    /// A decoded copy at most `pixels` on its longest side; ImageIO never decodes the full image.
    nonisolated private static func decode(_ png: Data, pixels: CGFloat) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(png as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: pixels,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
    }

    /// A row's icon for an image clip: a small thumbnail, made once.
    func thumbnail(named name: String) -> NSImage? {
        if let t = thumbnails[name] { return t }
        let t = png(named: name).flatMap { Attachments.decode($0, pixels: 96) }.map { NSImage(cgImage: $0, size: .zero) }
        thumbnails[name] = t
        return t
    }

    // MARK: formatting

    private func richBase(_ text: String) -> URL { dir.appendingPathComponent("t" + Attachments.hash(Data(text.utf8))) }

    /// Keeps `rich` as the formatting of `text`, replacing any it had.
    func keepRich(_ rich: RichText?, for text: String) {
        let base = richBase(text)
        for f in [RichText.Format.rtf, .html] { try? FileManager.default.removeItem(at: base.appendingPathExtension(f.rawValue)) }
        guard let rich else { return }
        _ = store.writeFile(rich.data, to: base.appendingPathExtension(rich.format.rawValue))
    }

    func rich(for text: String) -> RichText? {
        let base = richBase(text)
        for f in [RichText.Format.rtf, .html] {
            if let d = store.readFile(base.appendingPathExtension(f.rawValue)) { return RichText(data: d, format: f) }
        }
        return nil
    }

    func hasRich(for text: String) -> Bool {
        let base = richBase(text)
        return [RichText.Format.rtf, .html].contains { FileManager.default.fileExists(atPath: base.appendingPathExtension($0.rawValue).path) }
    }

    // MARK: cleaning up

    /// Undo and recovery can require keeping encrypted originals, but never plaintext copies.
    func removeUnused(keeping clips: [Clip], undoable: [Clip] = [], tidy: Bool = true) {
        var images = Set(clips.lazy.filter { $0.kind == .image }.map(\.imageName))
        let copies = (try? FileManager.default.contentsOfDirectory(atPath: tempDirectory.path)) ?? []
        for name in copies where name.hasSuffix(".png") && !images.contains(name) { removeTempCopy(ofImage: name) }
        if let quickLookCopy, !images.contains(quickLookCopy.lastPathComponent) { endQuickLook() }
        guard tidy else { return }
        images.formUnion(undoable.lazy.filter { $0.kind == .image }.map(\.imageName))
        let texts = [clips, undoable].joined().lazy.filter { $0.kind == .text }
        let rich = Set(texts.map { "t" + Attachments.hash(Data($0.text.utf8)) })
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for name in names {
            let url = dir.appendingPathComponent(name)
            let ext = url.pathExtension
            if ext == "png" {
                if images.contains(name) {
                    // Only an image saved before encryption is read whole, to encrypt it.
                    let head = (try? FileHandle(forReadingFrom: url))?.readData(ofLength: 4)
                    if let head, head != Data("PLS1".utf8), let d = try? Data(contentsOf: url) { _ = store.writeFile(d, to: url) }
                    continue
                }
                invalidateImage(name)
            } else if !(name.hasPrefix("t") && (ext == "rtf" || ext == "html")) || rich.contains(url.deletingPathExtension().lastPathComponent) {
                continue
            }
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: Quick Look and other apps

    /// Quick Look releases its copy when the panel closes. An external app can still be
    /// using the same image, so it gets a separate file until expiry, delete, clear or quit.
    func plainCopy(ofImage name: String, forQuickLook: Bool = false) -> URL? {
        let file = (name as NSString).lastPathComponent
        guard file.hasSuffix(".png") else { return nil }
        let tmp = forQuickLook ? tempDirectory.appendingPathComponent("QuickLook") : tempDirectory
        let url = tmp.appendingPathComponent(file)
        if forQuickLook {
            if quickLookCopy == url, FileManager.default.fileExists(atPath: url.path) { return url }
            endQuickLook()
        }
        guard let png = png(named: name) else { return nil }
        do {
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try png.write(to: url, options: .atomic)
            if forQuickLook { quickLookCopy = url }
            return url
        } catch { return nil }
    }

    func endQuickLook() {
        if let quickLookCopy { try? FileManager.default.removeItem(at: quickLookCopy) }
        quickLookCopy = nil
    }

    func removeTempCopy(ofImage name: String) {
        guard name.hasSuffix(".png"), (name as NSString).lastPathComponent == name else { return }
        if quickLookCopy?.lastPathComponent == name { endQuickLook() }
        try? FileManager.default.removeItem(at: tempDirectory.appendingPathComponent(name))
    }

    func removeTempCopies() {
        quickLookCopy = nil
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    nonisolated static var tempDir: URL { FileManager.default.temporaryDirectory.appendingPathComponent("Plasma") }

    nonisolated static func removeTempFiles() { try? FileManager.default.removeItem(at: tempDir) }

    /// The first 10 bytes of SHA-256, in hex: the file names older versions gave.
    nonisolated static func hash(_ data: Data) -> String {
        var sum = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &sum) }
        return sum.prefix(10).map { String(format: "%02x", $0) }.joined()
    }
}
