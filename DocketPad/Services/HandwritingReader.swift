import PencilKit
import UIKit
import Vision

/// Reads handwriting on a page with Apple's on-device text recognition.
/// Nothing leaves the iPad.
enum HandwritingReader {
    static func readLines(from drawing: PKDrawing) async throws -> [String] {
        guard !drawing.strokes.isEmpty else { return [] }
        let rect = drawing.bounds.insetBy(dx: -24, dy: -24)
        guard rect.width > 1, rect.height > 1 else { return [] }

        let image = await MainActor.run { render(drawing, in: rect) }
        guard let cgImage = image.cgImage else { return [] }

        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["en-GB", "en-US"]
            try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
            let observations = request.results ?? []
            // Vision's origin is bottom-left, so higher midY means higher on the page.
            return observations
                .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
                .compactMap { $0.topCandidates(1).first?.string }
        }.value
    }

    @MainActor
    private static func render(_ drawing: PKDrawing, in rect: CGRect) -> UIImage {
        var ink = UIImage()
        // Render as light mode so black ink stays black.
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = drawing.image(from: rect, scale: 2)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        return UIGraphicsImageRenderer(size: rect.size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: rect.size))
            ink.draw(in: CGRect(origin: .zero, size: rect.size))
        }
    }
}
