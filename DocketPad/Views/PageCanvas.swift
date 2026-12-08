import PencilKit
import SwiftUI
import UIKit

/// Which page to show. A new `id` asks again even for the same page.
struct ScrollRequest: Equatable {
    var id = UUID()
    var pageID: UUID
    var animated: Bool
}

/// A notebook you turn like paper: one page at a time, curling over from the corner.
/// Swipe or drag a corner with your finger to turn; Apple Pencil only ever writes.
/// Turning past the last page adds a new one. A page taller than the screen scrolls up
/// and down inside itself.
struct BookCanvas: UIViewControllerRepresentable {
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

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pager = UIPageViewController(
            transitionStyle: .pageCurl,
            navigationOrientation: .horizontal,
            options: [.spineLocation: NSNumber(value: UIPageViewController.SpineLocation.min.rawValue)]
        )
        pager.isDoubleSided = false
        pager.view.backgroundColor = .clear
        let coordinator = context.coordinator
        coordinator.pager = pager
        coordinator.update(from: self)
        pager.dataSource = coordinator
        pager.delegate = coordinator
        coordinator.restrictTurningToFingers()
        if let request = scrollRequest { coordinator.lastRequest = request.id }
        coordinator.show(currentPageID, animated: false)
        return pager
    }

    func updateUIViewController(_ pager: UIPageViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.update(from: self)
        if let request = scrollRequest, request.id != coordinator.lastRequest {
            coordinator.lastRequest = request.id
            coordinator.show(request.pageID, animated: request.animated)
        } else if coordinator.showingAddPage, coordinator.pages.last?.id == currentPageID {
            // A page was just added by turning past the end: swap it in.
            coordinator.show(currentPageID, animated: false)
        }
    }

    static func dismantleUIViewController(_ pager: UIPageViewController, coordinator: Coordinator) {
        coordinator.tearDown()
    }

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        weak var pager: UIPageViewController?
        var pages: [Page] = []
        var drawing: (UUID) -> PKDrawing = { _ in PKDrawing() }
        var onChange: (UUID, PKDrawing) -> Void = { _, _ in }
        var onAddPage: () -> Void = {}
        var setCurrent: (UUID) -> Void = { _ in }
        var pencilOnly = true
        var tidyWriting = false
        var smartWriting = false
        weak var smartUndo: SmartUndo?
        var drawingVersion = 0
        var lastRequest: UUID?
        /// True while the "new page" sheet past the end is showing.
        var showingAddPage = false

        let toolPicker = PKToolPicker()
        /// Page screens made so far, kept so turning back is instant.
        private var controllers: [UUID: PageController] = [:]

        override init() {
            super.init()
            toolPicker.colorUserInterfaceStyle = .light
            NotificationCenter.default.addObserver(
                self, selector: #selector(flushAll),
                name: UIApplication.willResignActiveNotification, object: nil
            )
        }

        var policy: PKCanvasViewDrawingPolicy {
            (pencilOnly && UIDevice.current.userInterfaceIdiom == .pad) ? .pencilOnly : .anyInput
        }

        func update(from canvas: BookCanvas) {
            pages = canvas.pages
            drawing = canvas.drawing
            onChange = canvas.onChange
            onAddPage = canvas.onAddPage
            let binding = canvas.$currentPageID
            setCurrent = { id in if binding.wrappedValue != id { binding.wrappedValue = id } }
            smartUndo = canvas.smartUndo
            pencilOnly = canvas.pencilOnly
            tidyWriting = canvas.tidyWriting
            smartWriting = canvas.smartWriting
            let reload = canvas.drawingVersion != drawingVersion
            drawingVersion = canvas.drawingVersion
            let live = Set(pages.map(\.id))
            for (id, controller) in controllers {
                guard live.contains(id), let page = pages.first(where: { $0.id == id }) else {
                    controller.ink.flush()
                    controllers[id] = nil
                    continue
                }
                controller.configure(page: page, coordinator: self)
                if reload { controller.ink.reload(drawing(id)) }
            }
        }

        /// Fingers turn pages; Pencil never does. Taps don't turn pages either, so a
        /// Pencil tap near the edge can't flip the page by accident.
        func restrictTurningToFingers() {
            for recognizer in pager?.gestureRecognizers ?? [] {
                if recognizer is UITapGestureRecognizer {
                    recognizer.isEnabled = false
                } else {
                    recognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
                    // Where fingers write (iPhone), turning takes two fingers.
                    if let pan = recognizer as? UIPanGestureRecognizer {
                        pan.minimumNumberOfTouches = policy == .anyInput ? 2 : 1
                    }
                }
            }
        }

        func controller(for pageID: UUID) -> PageController? {
            if let existing = controllers[pageID] { return existing }
            guard let page = pages.first(where: { $0.id == pageID }) else { return nil }
            let controller = PageController(page: page)
            controller.canvas.tool = toolPicker.selectedTool
            controller.configure(page: page, coordinator: self)
            controller.ink.load(drawing(page.id))
            controllers[pageID] = controller
            return controller
        }

        func show(_ pageID: UUID, animated: Bool) {
            guard let pager, let target = controller(for: pageID) else { return }
            let currentIndex = (pager.viewControllers?.first as? PageController).flatMap { c in pages.firstIndex { $0.id == c.pageID } }
            let targetIndex = pages.firstIndex { $0.id == pageID } ?? 0
            let direction: UIPageViewController.NavigationDirection = (currentIndex ?? 0) <= targetIndex ? .forward : .reverse
            showingAddPage = false
            pager.setViewControllers([target], direction: direction, animated: animated && currentIndex != nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.focus(target) }
            }
            focus(target)
            trimCache(around: targetIndex)
        }

        /// Keeps the tool picker on the page in front.
        func focus(_ controller: PageController) {
            let canvas = controller.canvas
            toolPicker.addObserver(canvas)
            toolPicker.setVisible(true, forFirstResponder: canvas)
            if canvas.window != nil, !canvas.isFirstResponder { canvas.becomeFirstResponder() }
        }

        /// Only keep page screens near the one showing.
        private func trimCache(around index: Int) {
            let keep = Set(pages.enumerated().filter { abs($0.offset - index) <= 2 }.map(\.element.id))
            for (id, controller) in controllers where !keep.contains(id) {
                controller.ink.flush()
                toolPicker.setVisible(false, forFirstResponder: controller.canvas)
                toolPicker.removeObserver(controller.canvas)
                controllers[id] = nil
            }
        }

        @objc func flushAll() {
            for controller in controllers.values { controller.ink.flush() }
        }

        func tearDown() {
            flushAll()
            for controller in controllers.values {
                toolPicker.setVisible(false, forFirstResponder: controller.canvas)
                toolPicker.removeObserver(controller.canvas)
            }
            controllers = [:]
            NotificationCenter.default.removeObserver(self)
        }

        // MARK: Data source

        func pageViewController(_ pager: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
            if viewController is AddPageController { return pages.last.flatMap { controller(for: $0.id) } }
            guard let current = viewController as? PageController,
                  let index = pages.firstIndex(where: { $0.id == current.pageID }), index > 0 else { return nil }
            return controller(for: pages[index - 1].id)
        }

        func pageViewController(_ pager: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
            guard let current = viewController as? PageController,
                  let index = pages.firstIndex(where: { $0.id == current.pageID }) else { return nil }
            if index + 1 < pages.count { return controller(for: pages[index + 1].id) }
            return AddPageController(layout: pages[index].layout)
        }

        // MARK: Delegate

        func pageViewController(_ pager: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            guard completed, let shown = pager.viewControllers?.first else { return }
            if shown is AddPageController {
                // Turned past the last page: make a new one, then swap it in.
                showingAddPage = true
                onAddPage()
                return
            }
            if let page = shown as? PageController {
                focus(page)
                setCurrent(page.pageID)
                if let index = pages.firstIndex(where: { $0.id == page.pageID }) { trimCache(around: index) }
            }
        }
    }
}

/// One page on screen: its paper and ink, scrolling up and down if taller than the screen.
final class PageController: UIViewController {
    let pageID: UUID
    let canvas = PaperCanvasView()
    let ink: PageInk

    init(page: Page) {
        pageID = page.id
        ink = PageInk(pageID: page.id, layout: page.layout)
        super.init(nibName: nil, bundle: nil)
        ink.canvas = canvas
        canvas.layout = page.layout
        canvas.sheetNumber = page.sheetNumber
        canvas.delegate = ink
        canvas.backgroundColor = .white
        canvas.isOpaque = true
        canvas.overrideUserInterfaceStyle = .light
        canvas.alwaysBounceVertical = true
        canvas.showsVerticalScrollIndicator = true
        canvas.contentInsetAdjustmentBehavior = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        view = canvas
    }

    @MainActor
    func configure(page: Page, coordinator: BookCanvas.Coordinator) {
        canvas.layout = page.layout
        canvas.sheetNumber = page.sheetNumber
        canvas.drawingPolicy = coordinator.policy
        ink.layout = page.layout
        ink.onChange = coordinator.onChange
        ink.tidyWriting = coordinator.tidyWriting
        ink.smartWriting = coordinator.smartWriting
        ink.smartUndo = coordinator.smartUndo
    }
}

/// The blank sheet you see when you turn past the last page; turning onto it adds a page.
final class AddPageController: UIViewController {
    let layout: PageLayout

    init(layout: PageLayout) {
        self.layout = layout
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        let paper = UIImageView()
        paper.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(paper)
        let label = UILabel()
        label.text = "NEW PAGE"
        label.font = UIFont.monospacedSystemFont(ofSize: 14, weight: .semibold)
        label.textColor = UIColor(red: 0.42, green: 0.45, blue: 0.52, alpha: 1)
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            paper.topAnchor.constraint(equalTo: view.topAnchor),
            paper.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            paper.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            paper.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        paperView = paper
    }

    private weak var paperView: UIImageView?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        guard size.width > 0, paperView?.image?.size != size else { return }
        paperView?.image = PaperRenderer.image(for: layout, size: size, sheetNumber: 0)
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
        guard bounds.width > 0 else { return }
        // A4-shaped page; if it's taller than the screen it scrolls inside itself.
        let size = CGSize(width: bounds.width, height: max(bounds.width * 1.414, bounds.height))
        if contentSize != size { contentSize = size }
        if paperSize != size {
            paperSize = size
            paperView.image = PaperRenderer.image(for: layout, size: size, sheetNumber: sheetNumber)
            paperView.frame = CGRect(origin: .zero, size: size)
        }
        sendSubviewToBack(paperView)
    }
}
