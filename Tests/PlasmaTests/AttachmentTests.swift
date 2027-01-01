import AppKit
import PlasmaCore
import Testing
@testable import Plasma

@MainActor
struct AttachmentTests {
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var attachments: Attachments {
        Attachments(store: HistoryStore(dir: dir, sealer: AESSealer(passphrase: "attachments")),
                    tempDirectory: dir.appendingPathComponent("preview"))
    }

    private func image() throws -> Plasma.Pasteboard.Image {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1,
                                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                               isPlanar: false, colorSpaceName: .deviceRGB,
                                               bytesPerRow: 0, bitsPerPixel: 0))
        rep.bitmapData?[0] = 255
        rep.bitmapData?[3] = 255
        return Plasma.Pasteboard.Image(png: try #require(rep.representation(using: .png, properties: [:])), width: 1, height: 1)
    }

    @Test func quickLookAndExternalCopiesHaveSeparateLifetimes() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let files = attachments
        let original = try image()
        let clip = Clip(id: 1, text: try #require(files.saveImage(original)), kind: .image)
        let open = try #require(files.plainCopy(ofImage: clip.imageName))
        let look = try #require(files.plainCopy(ofImage: clip.imageName, forQuickLook: true))
        files.endQuickLook()
        #expect(!FileManager.default.fileExists(atPath: look.path))
        files.removeUnused(keeping: [clip])
        #expect(try Data(contentsOf: open) == original.png)

        // An expired copy is unlinked, even if an external viewer still has it open.
        let reader = try FileHandle(forReadingFrom: open)
        defer { try? reader.close() }
        files.removeUnused(keeping: [])
        #expect(!FileManager.default.fileExists(atPath: open.path))
        #expect(files.png(named: clip.imageName) == nil)
        #expect(try reader.readToEnd() == original.png)
    }

    @Test func undoAndRecoveryKeepOnlyEncryptedOriginals() throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let files = attachments
        let original = try image()
        let clip = Clip(id: 1, text: try #require(files.saveImage(original)), kind: .image)
        for tidy in [true, false] {
            let open = try #require(files.plainCopy(ofImage: clip.imageName))
            let look = try #require(files.plainCopy(ofImage: clip.imageName, forQuickLook: true))
            files.removeUnused(keeping: [], undoable: tidy ? [clip] : [], tidy: tidy)
            #expect(!FileManager.default.fileExists(atPath: open.path))
            #expect(!FileManager.default.fileExists(atPath: look.path))
            #expect(files.png(named: clip.imageName) == original.png)
        }
    }

    @Test func recopyRepairsDamagedBytesAndInvalidatesPreview() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let files = attachments
        let original = try image()
        let name = Clip.pngName(try #require(files.saveImage(original)))
        let url = files.url(ofImage: name)
        for bytes in [Data(), Data(original.png.prefix(12))] {
            try bytes.write(to: url)
            #expect(files.saveImage(original) != nil)
            #expect(files.png(named: name) == original.png)
        }
        try FileManager.default.removeItem(at: url)
        guard case .unreadable = try await decoded(files, name) else { Issue.record("missing preview should fail"); return }
        #expect(files.saveImage(original) != nil)
        guard case .image = try await decoded(files, name) else { Issue.record("repaired preview was stale"); return }
    }

    @Test func repairedImageSupersedesAnOutstandingDecode() async throws {
        defer { try? FileManager.default.removeItem(at: dir) }
        let files = attachments
        let original = try image()
        let name = Attachments.hash(original.png) + ".png"
        _ = files.preview(named: name, pixels: 32) { Issue.record("an obsolete request completed") }
        // Stay on the main actor until the repair invalidates the first request.
        #expect(files.saveImage(original) != nil)
        guard case .image = try await decoded(files, name) else { Issue.record("expected the repaired preview"); return }
    }

    private func decoded(_ files: Attachments, _ name: String) async throws -> Attachments.Preview {
        for _ in 0..<500 {
            let result = files.preview(named: name, pixels: 32, ready: {})
            if case .loading = result { try await Task.sleep(for: .milliseconds(10)) }
            else { return result }
        }
        return .loading
    }
}
