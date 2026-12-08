import PencilKit
import UIKit
import Vision

/// Reads handwriting written on a page, on the device.
///
/// On iOS 27 and later it uses PencilKit's handwriting recogniser, the one behind Notes and
/// Freeform, which reads the pen strokes themselves rather than a picture of them. Older
/// versions fall back to Vision reading a rendered image.
enum HandwritingReader {
    /// One line of writing on the page and the strokes it's made of.
    struct Line {
        var text: String
        var strokeIndices: [Int]
        var bounds: CGRect
    }

    /// True when the app was built with the iOS 27 SDK, so PencilKit's recogniser is included.
    static var includesPencilKitRecognizer: Bool {
        #if IOS27_SDK
        return true
        #else
        return false
        #endif
    }

    /// Reads every line of writing on the page, top to bottom. With a Claude key set, the
    /// whole page goes to Claude in one go (much better with messy writing); otherwise, or if
    /// that fails, it's read on the iPad.
    @MainActor
    static func readLines(from drawing: PKDrawing) async throws -> [String] {
        if ClaudePhotoReader.isConfigured, !drawing.strokes.isEmpty {
            let rect = drawing.bounds.insetBy(dx: -16, dy: -16)
            let image = render(drawing, in: rect)
            if let lines = try? await ClaudePhotoReader.transcribe(image, instructions: ClaudePhotoReader.instructions),
               lines.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                return lines
            }
        }
        return await lines(in: drawing).map(\.text)
    }

    @MainActor
    static func lines(in drawing: PKDrawing) async -> [Line] {
        let strokes = drawing.strokes
        let writing = strokes.indices.filter { HandwritingTidier.isWriting(strokes[$0]) }
        let groups = HandwritingTidier.groupIntoLines(writing, strokes: strokes)
            .map { group -> (group: [Int], bounds: CGRect) in
                (group, group.reduce(CGRect.null) { $0.union(strokes[$1].renderBounds) })
            }
            .sorted { $0.bounds.minY < $1.bounds.minY }

        var result: [Line] = []
        for (group, bounds) in groups {
            guard let text = await read(group.map { strokes[$0] }, bounds: bounds), !text.isEmpty else { continue }
            result.append(Line(text: text, strokeIndices: group, bounds: bounds))
        }
        return result
    }

    /// Reads one line of ink. Returns nil when nothing readable is there.
    /// Claude first when a key is set, then PencilKit (iOS 27), then Vision.
    @MainActor
    static func read(_ strokes: [PKStroke], bounds: CGRect) async -> String? {
        if ClaudePhotoReader.isConfigured {
            let rect = bounds.insetBy(dx: -12, dy: -12)
            if rect.width > 1, rect.height > 1,
               let lines = try? await ClaudePhotoReader.transcribe(render(PKDrawing(strokes: strokes), in: rect), instructions: ClaudePhotoReader.lineInstructions) {
                let text = lines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { return text }
            }
        }
        #if IOS27_SDK
        if #available(iOS 27.0, *) {
            if let text = await readWithPencilKit(strokes, bounds: bounds) { return text }
        }
        #endif
        return await readWithVision(strokes, bounds: bounds)
    }

    #if IOS27_SDK
    /// PencilKit's recogniser reads best at the size of writing on A4 paper, in points.
    @available(iOS 27.0, *)
    private static func readWithPencilKit(_ strokes: [PKStroke], bounds: CGRect) async -> String? {
        let pageWidth = max(bounds.maxX + 40, 600)
        let scale = 595 / pageWidth
        let fit = CGAffineTransform(scaleX: scale, y: scale)
        let scaled = strokes.map { stroke -> PKStroke in
            var copy = stroke
            copy.transform = stroke.transform.concatenating(fit)
            return copy
        }
        let recognizer = PKStrokeRecognizer()
        await recognizer.updateDrawing(PKDrawing(strokes: scaled))
        let text: String? = await recognizer.recognizedText()
        let clean = (text ?? "")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.rangeOfCharacter(from: .alphanumerics) == nil ? nil : clean
    }
    #endif

    /// Fallback: render the line and read it with Vision.
    @MainActor
    private static func readWithVision(_ strokes: [PKStroke], bounds: CGRect) async -> String? {
        let rect = bounds.insetBy(dx: -12, dy: -12)
        guard rect.width > 1, rect.height > 1 else { return nil }
        let image = render(PKDrawing(strokes: strokes), in: rect)
        guard let cgImage = image.cgImage else { return nil }
        return try? await Task.detached(priority: .userInitiated) { () -> String? in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
            let candidates = (request.results ?? [])
                .sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                .compactMap { $0.topCandidates(1).first }
            guard !candidates.isEmpty,
                  (candidates.map(\.confidence).min() ?? 0) >= 0.3 else { return nil }
            let text = candidates.map(\.string).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : text
        }.value
    }

    @MainActor
    static func render(_ drawing: PKDrawing, in rect: CGRect) -> UIImage {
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
