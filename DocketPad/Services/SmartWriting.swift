import PencilKit
import UIKit
import Vision

/// Smart writing: reads a line of your handwriting and rewrites it in a neat handwriting
/// style, as real ink, sat on the ruled line. Lines it can't read confidently are left as
/// you wrote them.
enum SmartWriting {
    struct Result {
        var strokes: [PKStroke]
        var convertedLines: Int
    }

    /// Below this, a reading is too unsure to replace your writing with.
    static let minimumConfidence: Float = 0.4

    /// Converts the writing in `strokes[start...]`, one line at a time.
    @MainActor
    static func convert(
        _ strokes: [PKStroke],
        from start: Int,
        layout: PageLayout,
        pageWidth: CGFloat,
        style: HandwritingStyle
    ) async -> Result {
        guard start < strokes.count else { return Result(strokes: strokes, convertedLines: 0) }
        let fresh = Array(start..<strokes.count).filter { HandwritingTidier.isWriting(strokes[$0]) }
        let lines = HandwritingTidier.groupIntoLines(fresh, strokes: strokes)
        let spacing = PaperRenderer.ruleSpacing

        var replaced = Set<Int>()
        var added: [PKStroke] = []
        for line in lines {
            let lineStrokes = line.map { strokes[$0] }
            let bounds = lineStrokes.reduce(CGRect.null) { $0.union($1.renderBounds) }
            guard bounds.width >= 24, bounds.height <= spacing * 2.6 else { continue }
            guard let text = await read(lineStrokes, bounds: bounds) else { continue }

            let bottoms = HandwritingTidier.strokeBottoms(lineStrokes).map(\.y).sorted()
            let measured = bottoms[bottoms.count / 2]
            let baseline = HandwritingTidier.snapsToRules(layout)
                ? (HandwritingTidier.ruleBelow(measured).map { $0 - 2 } ?? measured)
                : measured
            let colour = lineStrokes.first?.ink.color ?? .black
            let result = HandwritingWriter.write(
                [text],
                in: WritingRegion(
                    x: max(8, bounds.minX),
                    width: max(pageWidth * 2, 200),
                    firstBaseline: baseline,
                    lastBaseline: baseline
                ),
                style: style,
                colour: colour
            )
            guard !result.strokes.isEmpty else { continue }
            replaced.formUnion(line)
            added.append(contentsOf: result.strokes)
        }

        guard !replaced.isEmpty else { return Result(strokes: strokes, convertedLines: 0) }
        let kept = strokes.indices.filter { !replaced.contains($0) }.map { strokes[$0] }
        let converted = lines.filter { line in line.allSatisfy { replaced.contains($0) } }.count
        return Result(strokes: kept + added, convertedLines: converted)
    }

    /// Reads one line of ink. Returns nil when it isn't confident.
    @MainActor
    static func read(_ strokes: [PKStroke], bounds: CGRect) async -> String? {
        let rect = bounds.insetBy(dx: -12, dy: -12)
        let drawing = PKDrawing(strokes: strokes)
        var ink = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = drawing.image(from: rect, scale: 2)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: rect.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: rect.size))
            ink.draw(in: CGRect(origin: .zero, size: rect.size))
        }
        guard let cgImage = image.cgImage else { return nil }

        return try? await Task.detached(priority: .userInitiated) { () -> String? in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["en-GB", "en-US"]
            try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
            let candidates = (request.results ?? [])
                .sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                .compactMap { $0.topCandidates(1).first }
            guard !candidates.isEmpty else { return nil }
            let confidence = candidates.map(\.confidence).min() ?? 0
            let text = candidates.map(\.string).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            guard confidence >= SmartWriting.minimumConfidence,
                  text.rangeOfCharacter(from: .letters) != nil else { return nil }
            return text
        }.value
    }
}

/// Lets the page offer an Undo after Smart writing changes a line.
@MainActor
final class SmartUndo: ObservableObject {
    @Published private(set) var message: String?
    private weak var canvas: PKCanvasView?
    private var before: PKDrawing?
    private var after: PKDrawing?
    private var onRestore: ((PKDrawing) -> Void)?
    private var hideTask: Task<Void, Never>?

    func offer(canvas: PKCanvasView, before: PKDrawing, after: PKDrawing, lines: Int, style: HandwritingStyle, onRestore: @escaping (PKDrawing) -> Void) {
        self.canvas = canvas
        self.before = before
        self.after = after
        self.onRestore = onRestore
        message = lines == 1 ? "Changed to \(style.title)" : "Changed \(lines) lines to \(style.title)"
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.clear()
        }
    }

    func undo() {
        defer { clear() }
        guard let canvas, let before, let after else { return }
        // Only if nothing else has been written since.
        guard canvas.drawing.strokes.count == after.strokes.count else { return }
        canvas.drawing = before
        onRestore?(before)
    }

    func clear() {
        message = nil
        before = nil
        after = nil
        onRestore = nil
    }
}
