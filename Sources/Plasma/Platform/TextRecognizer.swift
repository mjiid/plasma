import Foundation
import Vision

/// Reads the text in images on this Mac (Vision), one at a time in the background, so screenshots
/// can be found by what they say. The first read after a restart can take half a minute while macOS
/// prepares its model; later ones take a fraction of a second.
final class TextRecognizer: Sendable {
    /// Text kept from an image: for finding it, not reading it.
    private static let maxChars = 4_000
    private let queue = DispatchQueue(label: "plasma.read-text", qos: .utility)
    private let disabled = TestEnvironment.value("PLASMA_NO_OCR") != nil

    /// Reads the image `load` gives (off the main thread) and hands back its text, possibly empty,
    /// on the main queue; nil if reading failed.
    func read(_ load: @escaping @Sendable () -> Data?, then done: @escaping @MainActor @Sendable (String?) -> Void) {
        guard !disabled else { return }
        queue.async {
            guard let png = load() else { return }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.automaticallyDetectsLanguage = true
            var text: String?
            if (try? VNImageRequestHandler(data: png).perform([request])) != nil {
                let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                    .filter { !$0.isEmpty }.map { $0.replacingOccurrences(of: "\t", with: " ") }
                text = String(lines.joined(separator: "\n").prefix(TextRecognizer.maxChars))
            }
            DispatchQueue.main.async { done(text) }
        }
    }
}
