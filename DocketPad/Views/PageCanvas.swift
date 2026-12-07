import PencilKit
import SwiftUI
import UIKit

/// Where to scroll the book to. A new `id` asks again even for the same page.
struct ScrollRequest: Equatable {
    var id = UUID()
    var pageID: UUID
    var animated: Bool
}

/// The whole book as one continuous vertical scroll: each page is its own PencilKit canvas
/// with its paper underneath, stacked with a small gap, so you see the end of one page and
/// the start of the next as you scroll. Fingers scroll; Apple Pencil writes.
///
/// Pulling up past the end of the last page and letting go adds a new page.
struct BookCanvas: UIViewRepresentable {
    let pages: [Page]
    let drawing: (UUID) -> PKDrawing
    let pencilOnly: Bool
    var tidyWriting = false
    var smartWriting = false
    var smartUndo: SmartUndo?
    /// Bump to reload the ink of the pages on screen (after a photo, neaten or undo).
    var drawingVersion = 0
    @Binding var currentPageID: UUID
    var scrollRequest: ScrollRequest?
    var onAddPage: () -> Void = {}
    let onChange: (UUID, PKDrawing) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> BookScrollView {
        let view = BookScrollView()
        view.coordinator = context.coordinator
        view.delegate = context.coordinator
        context.coordinator.view = view
        context.coordinator.update(from: self)
        if let request = scrollRequest {
            context.coordinator.lastRequest = request.id
            view.pendingScroll = request.pageID
        } else {
            view.pendingScroll = currentPageID
        }
        return view
    }

    func updateUIView(_ view: BookScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.update(from: self)
        if let request = scrollRequest, request.id != coordinator.lastRequest {
            coordinator.lastRequest = request.id
            view.scroll(to: request.pageID, animated: request.animated)
        }
    }

    static func dismantleUIView(_ view: BookScrollView, coordinator: Coordinator) {
        coordinator.tearDown()
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var view: BookScrollView?
        var pages: [Page] = []
        var drawing: (UUID) -> PKDrawing = { _ in PKDrawing() }
        var onChange: (UUID, PKDrawing) -> Void = { _, _ in }
        var onAddPage: () -> Void = {}
        var setCurrent: (UUID) -> Void = { _ in }
        var currentPageID: UUID?
        var pencilOnly = true
        var tidyWriting = false
        var smartWriting = false
        weak var smartUndo: SmartUndo?
        var drawingVersion = 0
        var lastRequest: UUID?

        let toolPicker = PKToolPicker()
        /// Live canvases, only for pages on or near the screen.
        var inks: [UUID: PageInk] = [:]

        private var armed = false
        private let haptic = UIImpactFeedbackGenerator(style: .light)
        static let pullThreshold: CGFloat = 90

        override init() {
            super.init()
            toolPicker.colorUserInterfaceStyle = .light
            NotificationCenter.default.addObserver(
                self, selector: #selector(flushAll),
                name: UIApplication.willResignActiveNotification, object: nil
            )
        }

        /// Saves any page with unsaved ink (the app is going to the background).
        @objc func flushAll() {
            for ink in inks.values { ink.flush() }
        }

        func update(from canvas: BookCanvas) {
            let pagesChanged = pages.map(\.id) != canvas.pages.map(\.id)
            let layoutsChanged = pages.map(\.layout) != canvas.pages.map(\.layout)
            pages = canvas.pages
            drawing = canvas.drawing
            onChange = canvas.onChange
            onAddPage = canvas.onAddPage
            let binding = canvas.$currentPageID
            setCurrent = { id in
                if binding.wrappedValue != id { binding.wrappedValue = id }
            }
            currentPageID = canvas.currentPageID
            smartUndo = canvas.smartUndo
            let policyChanged = pencilOnly != canvas.pencilOnly
            pencilOnly = canvas.pencilOnly
            tidyWriting = canvas.tidyWriting
            smartWriting = canvas.smartWriting
            for ink in inks.values {
                ink.tidyWriting = tidyWriting
                ink.smartWriting = smartWriting
                ink.smartUndo = smartUndo
                ink.onChange = onChange
                if let page = pages.first(where: { $0.id == ink.pageID }) {
                    ink.layout = page.layout
                    ink.canvas?.layout = page.layout
                    ink.canvas?.sheetNumber = page.sheetNumber
                }
                if policyChanged { ink.canvas?.drawingPolicy = policy }
            }
            if canvas.drawingVersion != drawingVersion {
                drawingVersion = canvas.drawingVersion
                for ink in inks.values { ink.reload(drawing(ink.pageID)) }
            }
            view?.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            view?.panGestureRecognizer.minimumNumberOfTouches = policy == .anyInput ? 2 : 1
            if pagesChanged || layoutsChanged {
                view?.setNeedsLayout()
            }
        }

        var policy: PKCanvasViewDrawingPolicy {
            // An iPhone has no Pencil, so let fingers write there (two fingers scroll).
            (pencilOnly && UIDevice.current.userInterfaceIdiom == .pad) ? .pencilOnly : .anyInput
        }

        // MARK: Live canvases

        func ensureCanvases(near visible: CGRect, frames: [UUID: CGRect], in view: BookScrollView) {
            let wanted = visible.insetBy(dx: 0, dy: -visible.height)
            var keep = Set<UUID>()
            for page in pages {
                guard let frame = frames[page.id], frame.intersects(wanted) else { continue }
                keep.insert(page.id)
                let ink = inks[page.id] ?? makeInk(for: page, in: view)
                ink.canvas?.frame = frame
            }
            for (id, ink) in inks where !keep.contains(id) {
                removeInk(ink)
                inks[id] = nil
            }
            focusCurrent()
        }

        private func makeInk(for page: Page, in view: BookScrollView) -> PageInk {
            let canvas = PaperCanvasView()
            canvas.layout = page.layout
            canvas.sheetNumber = page.sheetNumber
            canvas.isScrollEnabled = false
            canvas.backgroundColor = .clear
            canvas.isOpaque = false
            canvas.overrideUserInterfaceStyle = .light
            canvas.drawingPolicy = policy
            canvas.tool = toolPicker.selectedTool
            // No layer shadow here: a shadow on a live canvas makes iPadOS redraw it off-screen
            // every frame and the ink lags behind the Pencil. The gap between pages shows the desk.

            let ink = PageInk(pageID: page.id, layout: page.layout)
            ink.canvas = canvas
            ink.onChange = onChange
            ink.tidyWriting = tidyWriting
            ink.smartWriting = smartWriting
            ink.smartUndo = smartUndo
            ink.load(drawing(page.id))
            canvas.delegate = ink

            toolPicker.addObserver(canvas)
            toolPicker.setVisible(true, forFirstResponder: canvas)
            view.addSubview(canvas)
            inks[page.id] = ink
            return ink
        }

        private func removeInk(_ ink: PageInk) {
            guard let canvas = ink.canvas else { return }
            ink.flush()
            toolPicker.setVisible(false, forFirstResponder: canvas)
            toolPicker.removeObserver(canvas)
            canvas.removeFromSuperview()
        }

        /// Keeps the tool picker showing by making the current page's canvas first responder.
        func focusCurrent() {
            guard let id = currentPageID, let canvas = inks[id]?.canvas, canvas.window != nil else { return }
            if !canvas.isFirstResponder { canvas.becomeFirstResponder() }
        }

        func tearDown() {
            for ink in inks.values { removeInk(ink) }
            inks = [:]
            NotificationCenter.default.removeObserver(self)
        }

        // MARK: Scrolling

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard let view = scrollView as? BookScrollView else { return }
            view.setNeedsLayout()
            if let id = view.pageAtCentre(), id != currentPageID {
                currentPageID = id
                let set = setCurrent
                DispatchQueue.main.async { set(id) }
            }
            guard scrollView.isDragging else { return }
            let past = view.distancePastEnd
            view.showPull(progress: past / Self.pullThreshold, armed: past >= Self.pullThreshold)
            let nowArmed = past >= Self.pullThreshold
            if nowArmed != armed {
                armed = nowArmed
                if nowArmed { haptic.impactOccurred() }
            }
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            haptic.prepare()
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            let add = armed
            armed = false
            (scrollView as? BookScrollView)?.showPull(progress: 0, armed: false)
            if add { onAddPage() }
            if !decelerate { focusCurrent() }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            focusCurrent()
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            focusCurrent()
        }
    }
}

/// The scroll view holding the stacked pages.
final class BookScrollView: UIScrollView {
    weak var coordinator: BookCanvas.Coordinator?
    /// Page to show once the width is known.
    var pendingScroll: UUID?

    static let gap: CGFloat = 18
    private(set) var frames: [UUID: CGRect] = [:]
    private var order: [UUID] = []
    private let pullLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        alwaysBounceVertical = true
        showsVerticalScrollIndicator = true
        backgroundColor = .clear
        delaysContentTouches = false
        pullLabel.font = UIFont.monospacedSystemFont(ofSize: 13, weight: .semibold)
        pullLabel.textAlignment = .center
        pullLabel.alpha = 0
        pullLabel.isAccessibilityElement = false
        addSubview(pullLabel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var pageHeight: CGFloat { bounds.width * 1.414 }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let coordinator, bounds.width > 0 else { return }
        let width = bounds.width
        let height = pageHeight
        var y: CGFloat = 0
        var newFrames: [UUID: CGRect] = [:]
        for page in coordinator.pages {
            newFrames[page.id] = CGRect(x: 0, y: y, width: width, height: height)
            y += height + Self.gap
        }
        frames = newFrames
        order = coordinator.pages.map(\.id)
        let total = max(0, y - Self.gap)
        let size = CGSize(width: width, height: total)
        if contentSize != size { contentSize = size }
        pullLabel.frame = CGRect(x: 0, y: total + 30, width: width, height: 20)

        if let target = pendingScroll, frames[target] != nil {
            pendingScroll = nil
            scroll(to: target, animated: false)
        }
        coordinator.ensureCanvases(near: CGRect(origin: contentOffset, size: bounds.size), frames: frames, in: self)
    }

    func scroll(to pageID: UUID, animated: Bool) {
        guard let frame = frames[pageID] else {
            pendingScroll = pageID
            setNeedsLayout()
            return
        }
        let maxY = max(-adjustedContentInset.top, contentSize.height - bounds.height + adjustedContentInset.bottom)
        let y = min(max(frame.minY - adjustedContentInset.top, -adjustedContentInset.top), maxY)
        setContentOffset(CGPoint(x: 0, y: y), animated: animated)
        if !animated { setNeedsLayout() }
    }

    /// The page under the middle of the screen.
    func pageAtCentre() -> UUID? {
        guard !order.isEmpty, pageHeight > 0 else { return nil }
        let centre = contentOffset.y + bounds.height / 2
        let index = Int(floor(centre / (pageHeight + Self.gap)))
        return order[min(max(index, 0), order.count - 1)]
    }

    /// How far you've dragged past the bottom of the last page.
    var distancePastEnd: CGFloat {
        contentOffset.y + bounds.height - adjustedContentInset.bottom - contentSize.height
    }

    func showPull(progress: CGFloat, armed: Bool) {
        pullLabel.alpha = min(1, max(0, progress))
        pullLabel.text = armed ? "LET GO FOR A NEW PAGE" : "PULL FOR A NEW PAGE"
        pullLabel.textColor = armed
            ? UIColor(red: 0.12, green: 0.18, blue: 0.36, alpha: 1)
            : UIColor(red: 0.42, green: 0.45, blue: 0.52, alpha: 1)
    }
}

/// One page's canvas: saves its ink, and does Tidy and Smart writing after a pause.
@MainActor
final class PageInk: NSObject, PKCanvasViewDelegate {
    let pageID: UUID
    var layout: PageLayout
    weak var canvas: PaperCanvasView?
    var onChange: (UUID, PKDrawing) -> Void = { _, _ in }
    var tidyWriting = false {
        didSet { if oldValue != tidyWriting { resetNeaten() } }
    }
    var smartWriting = false {
        didSet { if oldValue != smartWriting { resetNeaten() } }
    }
    weak var smartUndo: SmartUndo?

    /// Strokes before this index are settled (tidied, or there before Tidy/Smart was on).
    private var settledCount = 0
    private var usingTool = false
    private var applying = false
    private var converting = false
    private var dirty = false
    private var work: DispatchWorkItem?
    private var saveWork: DispatchWorkItem?
    /// Saving waits this long after the last stroke, so writing isn't slowed by disk work.
    static let saveDelay: TimeInterval = 0.8
    /// Pause after the last stroke before a line is neatened.
    static let delay: TimeInterval = 1.4

    init(pageID: UUID, layout: PageLayout) {
        self.pageID = pageID
        self.layout = layout
    }

    private var neatening: Bool { tidyWriting || smartWriting }

    private func resetNeaten() {
        work?.cancel()
        settledCount = canvas?.drawing.strokes.count ?? 0
    }

    func load(_ drawing: PKDrawing) {
        applying = true
        canvas?.drawing = drawing
        applying = false
        settledCount = drawing.strokes.count
    }

    /// Replaces the ink with what's saved (after a change made elsewhere).
    func reload(_ drawing: PKDrawing) {
        work?.cancel()
        saveWork?.cancel()
        dirty = false
        load(drawing)
    }

    /// Saves now if a change is waiting (before the canvas goes off screen).
    func flush() {
        work?.cancel()
        saveWork?.cancel()
        if dirty, let canvas {
            dirty = false
            onChange(pageID, canvas.drawing)
        }
    }

    private func scheduleSave() {
        dirty = true
        saveWork?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.flushSave() }
        }
        saveWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.saveDelay, execute: item)
    }

    private func flushSave() {
        guard dirty, let canvas else { return }
        dirty = false
        onChange(pageID, canvas.drawing)
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !applying else { return }
        scheduleSave()
        let count = canvasView.drawing.strokes.count
        if !neatening || count < settledCount {
            settledCount = neatening ? min(settledCount, count) : count
            if !neatening { return }
        }
        schedule(canvasView)
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        usingTool = true
        work?.cancel()
        saveWork?.cancel()
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        usingTool = false
        if dirty { scheduleSave() }
        if neatening { schedule(canvasView) }
    }

    private func schedule(_ canvasView: PKCanvasView) {
        work?.cancel()
        let item = DispatchWorkItem { [weak self, weak canvasView] in
            guard let self, let canvasView else { return }
            MainActor.assumeIsolated { self.neaten(canvasView) }
        }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay, execute: item)
    }

    private func neaten(_ canvasView: PKCanvasView) {
        guard neatening, !usingTool, !converting else { return }
        let before = canvasView.drawing
        let strokes = before.strokes
        guard settledCount < strokes.count else { return }
        let start = settledCount
        let tidied = tidyWriting ? HandwritingTidier.tidy(strokes, from: start, layout: layout) : strokes

        guard smartWriting else {
            settledCount = strokes.count
            guard tidied.indices.contains(where: { tidied[$0].transform != strokes[$0].transform }) else { return }
            apply(PKDrawing(strokes: tidied), to: canvasView)
            return
        }

        converting = true
        let style = HandwritingStyle.current
        let width = canvasView.bounds.width
        let layout = self.layout
        Task { @MainActor in
            let result = await SmartWriting.convert(tidied, from: start, layout: layout, pageWidth: width, style: style)
            converting = false
            // Something new was written while reading: try again after the next pause.
            guard canvasView.drawing.strokes.count == strokes.count else {
                schedule(canvasView)
                return
            }
            settledCount = result.strokes.count
            let changedByTidy = tidied.indices.contains { tidied[$0].transform != strokes[$0].transform }
            guard result.convertedLines > 0 || changedByTidy else { return }
            let after = PKDrawing(strokes: result.strokes)
            apply(after, to: canvasView)
            if result.convertedLines > 0 {
                let pageID = self.pageID
                smartUndo?.offer(canvas: canvasView, before: before, after: after, lines: result.convertedLines, style: style) { [weak self] restored in
                    guard let self else { return }
                    self.settledCount = restored.strokes.count
                    self.onChange(pageID, restored)
                }
            }
        }
    }

    private func apply(_ drawing: PKDrawing, to canvasView: PKCanvasView) {
        applying = true
        canvasView.drawing = drawing
        applying = false
        saveWork?.cancel()
        dirty = false
        onChange(pageID, drawing)
    }
}

/// PKCanvasView with a paper image behind the ink, sized to one A4-shaped page.
final class PaperCanvasView: PKCanvasView {
    var layout: PageLayout = .lined {
        didSet { if oldValue != layout { invalidatePaper() } }
    }
    var sheetNumber: Int = 0 {
        didSet { if oldValue != sheetNumber { invalidatePaper() } }
    }

    private let paperView = UIImageView()
    private var paperSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        paperView.isUserInteractionEnabled = false
        paperView.accessibilityElementsHidden = true
        insertSubview(paperView, at: 0)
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
        let size = bounds.size
        guard size.width > 0 else { return }
        if contentSize != size { contentSize = size }
        if paperSize != size {
            paperSize = size
            paperView.image = PaperRenderer.image(for: layout, size: size, sheetNumber: sheetNumber)
            paperView.frame = CGRect(origin: .zero, size: size)
        }
        sendSubviewToBack(paperView)
    }
}
