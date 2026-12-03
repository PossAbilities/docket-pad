import PencilKit
import SwiftUI
import UIKit

/// A PencilKit canvas with the page's paper drawn underneath.
/// With `pencilOnly`, only Apple Pencil writes: a resting hand or finger is ignored,
/// and fingers scroll instead.
struct PageCanvas: UIViewRepresentable {
    let layout: PageLayout
    let sheetNumber: Int
    let initialDrawing: PKDrawing
    let pencilOnly: Bool
    let onChange: (PKDrawing) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onChange: onChange)
    }

    func makeUIView(context: Context) -> PaperCanvasView {
        let canvas = PaperCanvasView()
        canvas.layout = layout
        canvas.sheetNumber = sheetNumber
        canvas.drawing = initialDrawing
        canvas.delegate = context.coordinator
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.alwaysBounceVertical = true
        canvas.drawingPolicy = policy
        canvas.tool = PKInkingTool(.pen, color: .black, width: 3)

        let picker = context.coordinator.toolPicker
        picker.colorUserInterfaceStyle = .light
        picker.setVisible(true, forFirstResponder: canvas)
        picker.addObserver(canvas)
        DispatchQueue.main.async { canvas.becomeFirstResponder() }
        return canvas
    }

    func updateUIView(_ canvas: PaperCanvasView, context: Context) {
        context.coordinator.onChange = onChange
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
        let toolPicker = PKToolPicker()

        init(onChange: @escaping (PKDrawing) -> Void) {
            self.onChange = onChange
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            onChange(canvasView.drawing)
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
    }
}
