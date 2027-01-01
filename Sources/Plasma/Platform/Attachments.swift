import AppKit
import CommonCrypto
import PlasmaCore

/// What's saved beside the history in `images/`, encrypted like it: each image clip's PNG, and
/// the formatting a text clip was copied with.
@MainActor
final class Attachments {
    private let store: HistoryStore
    private var thumbnails: [String: NSImage] = [:]
    /// The last preview made (typing redraws the same selected image often), and the one being made.
    private var preview: (key: String, value: Preview)?
    private var decoding: String?
    private let decoder = DispatchQueue(label: "plasma.preview", qos: .userInitiated)

    enum Preview {
        case loading, unreadable
        case image(NSImage)
    }

    init(store: HistoryStore) { self.store = store }

    private var dir: URL { store.imagesDir }

    func url(ofImage name: String) -> URL { dir.appendingPathComponent((name as NSString).lastPathComponent) }

    // MARK: images

    /// Saves a copied image as `<hash>.png` (a repeat copy reuses the file, or repairs it if it
    /// can't be read) and answers the clip text, `Image W × H\nNAME.png`.
    func saveImage(_ image: Pasteboard.Image) -> String? {
        let name = Attachments.hash(image.png) + ".png"
        if png(named: name) == nil, !store.writeFile(image.png, to: url(ofImage: name)) { return nil }
        return "Image \(image.width) × \(image.height)\n\(name)"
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
        let key = "\(name) \(pixels)"
        if let preview, preview.key == key { return preview.value }
        guard decoding != key else { return .loading }
        decoding = key
        let load = loader(forImage: name)
        decoder.async {
            let cg = load().flatMap { Attachments.decode($0, pixels: pixels) }
            Task { @MainActor in
                guard self.decoding == key else { return }  // another image was picked meanwhile
                self.decoding = nil
                self.preview = (key, cg.map { .image(NSImage(cgImage: $0, size: .zero)) } ?? .unreadable)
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

    /// Removes the files no kept clip uses, and encrypts PNGs saved before encryption.
    func removeUnused(keeping clips: [Clip]) {
        let images = Set(clips.lazy.filter { $0.kind == .image }.map(\.imageName))
        let rich = Set(clips.lazy.filter { $0.kind == .text }.map { "t" + Attachments.hash(Data($0.text.utf8)) })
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
                thumbnails[name] = nil
            } else if !(name.hasPrefix("t") && (ext == "rtf" || ext == "html")) || rich.contains(url.deletingPathExtension().lastPathComponent) {
                continue
            }
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: Quick Look and other apps

    /// Other apps need a plain file: a decrypted copy in a private temporary folder, removed when
    /// Plasma quits or next starts.
    func plainCopy(ofImage name: String) -> URL? {
        guard let png = png(named: name) else { return nil }
        let tmp = Attachments.tempDir
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = tmp.appendingPathComponent((name as NSString).lastPathComponent)
        return (try? png.write(to: url, options: .atomic)) != nil ? url : nil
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
