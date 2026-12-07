import PencilKit
import SwiftUI
import UIKit

/// A PencilKit canvas with the page's paper drawn underneath.
/// With `pencilOnly`, only Apple Pencil writes: a resting hand or finger is ignored,
/// and fingers scroll instead.
///
/// Dragging past the bottom of the page and letting go turns to the next page (or adds
/// one on the last page); dragging past the top goes back.
struct PageCanvas: UIViewRepresentable {
    let layout: PageLayout
    let sheetNumber: Int
    let initialDrawing: PKDrawing
    let pencilOnly: Bool
    var isLastPage = true
    var isFirstPage = true
    /// Open scrolled to the bottom, for when you've come back up from the next page.
    var startAtBottom = false
    var onPullNext: () -> Void = {}
    var onPullPrevious: () -> Void = {}
    /// Level each new line of writing and sit it on the rule after a pause.
    var tidyWriting = false
    /// Rewrite each new line in the chosen handwriting style after a pause.
    var smartWriting = false
    var smartUndo: SmartUndo?
    let onChange: (PKDrawing) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onChange: onChange)
    }

    func makeUIView(context: Context) -> PaperCanvasView {
        let canvas = PaperCanvasView()
        canvas.layout = layout
        canvas.sheetNumber = sheetNumber
        canvas.drawing = initialDrawing
        context.coordinator.tidiedCount = initialDrawing.strokes.count
        canvas.delegate = context.coordinator
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.alwaysBounceVertical = true
        canvas.drawingPolicy = policy
        canvas.tool = PKInkingTool(.pen, color: .black, width: 3)
        canvas.startAtBottom = startAtBottom
        context.coordinator.configure(self)
        canvas.updatePullLabels(isLastPage: isLastPage, isFirstPage: isFirstPage)

        let picker = context.coordinator.toolPicker
        picker.colorUserInterfaceStyle = .light
        picker.setVisible(true, forFirstResponder: canvas)
        picker.addObserver(canvas)
        DispatchQueue.main.async { canvas.becomeFirstResponder() }
        return canvas
    }

    func updateUIView(_ canvas: PaperCanvasView, context: Context) {
        context.coordinator.onChange = onChange
        context.coordinator.configure(self)
        canvas.updatePullLabels(isLastPage: isLastPage, isFirstPage: isFirstPage)
        canvas.drawingPolicy = policy
        canvas.layout = layout
        canvas.sheetNumber = sheetNumber
    }

    static func dismantleUIView(_ canvas: PaperCanvasView, coordinator: Coordinator) {
        coordinator.toolPicker.setVisible(false, forFirstResponder: canvas)
        coordinator.toolPicker.removeObserver(canvas)
    }

    private var policy: PKCanvasViewDrawingPolicy {
        // An iPhone has no Pencil, so let fingers write there.
        (pencilOnly && UIDevice.current.userInterfaceIdiom == .pad) ? .pencilOnly : .anyInput
    }

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var onChange: (PKDrawing) -> Void
        var onPullNext: () -> Void = {}
        var onPullPrevious: () -> Void = {}
        var isFirstPage = true
        let toolPicker = PKToolPicker()

        /// How far past the edge you drag before letting go turns the page.
        static let threshold: CGFloat = 90
        private var armed: PaperCanvasView.PullEdge?
        private let haptic = UIImpactFeedbackGenerator(style: .light)

        init(onChange: @escaping (PKDrawing) -> Void) {
            self.onChange = onChange
        }

        func configure(_ canvas: PageCanvas) {
            onPullNext = canvas.onPullNext
            onPullPrevious = canvas.onPullPrevious
            isFirstPage = canvas.isFirstPage
            layout = canvas.layout
            smartUndo = canvas.smartUndo
            if canvas.tidyWriting != tidyWriting || canvas.smartWriting != smartWriting {
                tidyWriting = canvas.tidyWriting
                smartWriting = canvas.smartWriting
                tidyWork?.cancel()
            }
        }

        private var neatening: Bool { tidyWriting || smartWriting }
        weak var smartUndo: SmartUndo?
        var smartWriting = false
        private var converting = false

        // MARK: Tidy writing

        var tidyWriting = false
        var layout: PageLayout = .lined
        /// Strokes before this index have already been tidied (or were there when the page opened).
        var tidiedCount = 0
        private var usingTool = false
        private var applyingTidy = false
        private var tidyWork: DispatchWorkItem?
        /// Pause after the last stroke before a line is tidied.
        static let tidyDelay: TimeInterval = 1.4

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            onChange(canvasView.drawing)
            guard !applyingTidy else { return }
            let count = canvasView.drawing.strokes.count
            if !neatening || count < tidiedCount {
                // Erasing or switched off: don't go back and change older writing later.
                tidiedCount = neatening ? min(tidiedCount, count) : count
                if !neatening { return }
            }
            scheduleTidy(canvasView)
        }

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            usingTool = true
            tidyWork?.cancel()
        }

        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            usingTool = false
            if neatening { scheduleTidy(canvasView) }
        }

        private func scheduleTidy(_ canvasView: PKCanvasView) {
            tidyWork?.cancel()
            let work = DispatchWorkItem { [weak self, weak canvasView] in
                guard let self, let canvasView else { return }
                MainActor.assumeIsolated { self.tidy(canvasView) }
            }
            tidyWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.tidyDelay, execute: work)
        }

        private func tidy(_ canvasView: PKCanvasView) {
            guard neatening, !usingTool, !converting else { return }
            let before = canvasView.drawing
            let strokes = before.strokes
            guard tidiedCount < strokes.count else { return }
            let start = tidiedCount
            let tidied = tidyWriting ? HandwritingTidier.tidy(strokes, from: start, layout: layout) : strokes

            guard smartWriting else {
                tidiedCount = strokes.count
                guard tidied.indices.contains(where: { tidied[$0].transform != strokes[$0].transform }) else { return }
                apply(PKDrawing(strokes: tidied), to: canvasView)
                return
            }

            converting = true
            let style = HandwritingStyle.current
            let width = canvasView.bounds.width
            Task { @MainActor in
                let result = await SmartWriting.convert(tidied, from: start, layout: layout, pageWidth: width, style: style)
                converting = false
                // Something new was written while reading: try again after the next pause.
                guard canvasView.drawing.strokes.count == strokes.count else {
                    scheduleTidy(canvasView)
                    return
                }
                tidiedCount = result.strokes.count
                let changedByTidy = tidied.indices.contains { tidied[$0].transform != strokes[$0].transform }
                guard result.convertedLines > 0 || changedByTidy else { return }
                let after = PKDrawing(strokes: result.strokes)
                apply(after, to: canvasView)
                if result.convertedLines > 0 {
                    smartUndo?.offer(canvas: canvasView, before: before, after: after, lines: result.convertedLines, style: style) { [weak self] restored in
                        guard let self else { return }
                        self.tidiedCount = restored.strokes.count
                        self.onChange(restored)
                    }
                }
            }
        }

        private func apply(_ drawing: PKDrawing, to canvasView: PKCanvasView) {
            applyingTidy = true
            canvasView.drawing = drawing
            applyingTidy = false
            onChange(canvasView.drawing)
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            haptic.prepare()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard let canvas = scrollView as? PaperCanvasView, scrollView.isDragging else { return }
            let edge = canvas.pull(threshold: Self.threshold, allowTop: !isFirstPage)
            if edge != armed {
                armed = edge
                if edge != nil { haptic.impactOccurred() }
                canvas.setPullArmed(edge)
            }
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            let edge = armed
            armed = nil
            (scrollView as? PaperCanvasView)?.setPullArmed(nil)
            switch edge {
            case .bottom: onPullNext()
            case .top: onPullPrevious()
            case nil: break
            }
        }
    }
}

/// PKCanvasView with a paper image behind the ink. The page is A4-shaped and scrolls vertically.
final class PaperCanvasView: PKCanvasView {
    var layout: PageLayout = .lined {
        didSet { if oldValue != layout { invalidatePaper() } }
    }
    var sheetNumber: Int = 0 {
        didSet { if oldValue != sheetNumber { invalidatePaper() } }
    }

    enum PullEdge { case top, bottom }

    var startAtBottom = false
    private var didInitialScroll = false

    private let paperView = UIImageView()
    private var paperSize: CGSize = .zero
    private let bottomLabel = PaperCanvasView.makePullLabel()
    private let topLabel = PaperCanvasView.makePullLabel()
    private var bottomText = ("", "")
    private var topText = ("", "")

    override init(frame: CGRect) {
        super.init(frame: frame)
        paperView.isUserInteractionEnabled = false
        paperView.accessibilityElementsHidden = true
        insertSubview(paperView, at: 0)
        addSubview(bottomLabel)
        addSubview(topLabel)
    }

    private static func makePullLabel() -> UILabel {
        let label = UILabel()
        label.font = UIFont.monospacedSystemFont(ofSize: 13, weight: .semibold)
        label.textColor = UIColor(red: 0.42, green: 0.45, blue: 0.52, alpha: 1)
        label.textAlignment = .center
        label.isUserInteractionEnabled = false
        label.isAccessibilityElement = false
        label.alpha = 0
        return label
    }

    /// Text shown while pulling (before and after the turn point).
    func updatePullLabels(isLastPage: Bool, isFirstPage: Bool) {
        bottomText = isLastPage
            ? ("PULL FOR A NEW PAGE", "LET GO FOR A NEW PAGE")
            : ("PULL FOR THE NEXT PAGE", "LET GO FOR THE NEXT PAGE")
        topText = isFirstPage ? ("", "") : ("PULL FOR THE PAGE BEFORE", "LET GO FOR THE PAGE BEFORE")
        bottomLabel.text = bottomText.0
        topLabel.text = topText.0
    }

    /// Which edge you've dragged past far enough to turn the page, if any.
    func pull(threshold: CGFloat, allowTop: Bool) -> PullEdge? {
        let y = contentOffset.y
        let pastBottom = y + bounds.height - adjustedContentInset.bottom - contentSize.height
        let pastTop = -(y + adjustedContentInset.top)
        bottomLabel.alpha = min(1, max(0, pastBottom / threshold))
        topLabel.alpha = allowTop ? min(1, max(0, pastTop / threshold)) : 0
        if pastBottom >= threshold { return .bottom }
        if allowTop, pastTop >= threshold { return .top }
        return nil
    }

    func setPullArmed(_ edge: PullEdge?) {
        bottomLabel.text = edge == .bottom ? bottomText.1 : bottomText.0
        topLabel.text = edge == .top ? topText.1 : topText.0
        let ink = UIColor(red: 0.12, green: 0.18, blue: 0.36, alpha: 1)
        let muted = UIColor(red: 0.42, green: 0.45, blue: 0.52, alpha: 1)
        bottomLabel.textColor = edge == .bottom ? ink : muted
        topLabel.textColor = edge == .top ? ink : muted
        if edge == nil {
            bottomLabel.alpha = 0
            topLabel.alpha = 0
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    private func invalidatePaper() {
        paperSize = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        guard width > 0 else { return }
        let size = CGSize(width: width, height: max(width * 1.414, bounds.height))
        if contentSize != size {
            contentSize = size
        }
        if paperSize != size {
            paperSize = size
            paperView.image = PaperRenderer.image(for: layout, size: size, sheetNumber: sheetNumber)
            paperView.frame = CGRect(origin: .zero, size: size)
        }
        sendSubviewToBack(paperView)
        bottomLabel.frame = CGRect(x: 0, y: size.height + 28, width: width, height: 20)
        topLabel.frame = CGRect(x: 0, y: -48, width: width, height: 20)

        if !didInitialScroll, bounds.height > 0 {
            didInitialScroll = true
            if startAtBottom {
                let bottom = max(-adjustedContentInset.top, size.height - bounds.height + adjustedContentInset.bottom)
                setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
            }
        }
    }
}
