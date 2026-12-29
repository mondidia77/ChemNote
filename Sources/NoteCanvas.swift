import SwiftUI
import PencilKit

/// Lets the editor read the scroll position of the live canvas.
final class CanvasRef {
    weak var view: PageCanvas?
}

/// A canvas that can be zoomed out until the page fits its width.
final class PageCanvas: PKCanvasView {
    var pageSize = notePageSize
    /// Whether a note opens with its full width visible instead of at 100%.
    var opensFitted = false
    private var fit: CGFloat?
    /// The point of the page between the two fingers when the pinch began.
    private var pinched = CGPoint.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        let newFit = min(bounds.width / pageSize.width, 1)
        guard newFit > 0, newFit != fit else { return }
        let isFirst = fit == nil
        // Stays fitted when the sidebar or the orientation changes the width.
        let wasFitted = fit.map { abs(zoomScale - $0) < 0.001 } ?? opensFitted
        fit = newFit
        minimumZoomScale = newFit
        maximumZoomScale = 5
        if wasFitted || zoomScale < newFit { zoomScale = newFit }
        guard isFirst else { return }
        contentOffset = .zero
        pinchGestureRecognizer?.addTarget(self, action: #selector(pinch))
    }

    /// Zooms around the middle of the visible part.
    func zoom(to scale: CGFloat) {
        let middle = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
        zoom(to: scale, keeping: pagePoint(at: middle), at: middle)
    }

    private func pagePoint(at point: CGPoint) -> CGPoint {
        CGPoint(x: (contentOffset.x + point.x) / zoomScale, y: (contentOffset.y + point.y) / zoomScale)
    }

    private func zoom(to scale: CGFloat, keeping page: CGPoint, at point: CGPoint) {
        zoomScale = min(max(scale, minimumZoomScale), maximumZoomScale)
        contentOffset = CGPoint(
            x: min(max(page.x * zoomScale - point.x, 0), max(contentSize.width - bounds.width, 0)),
            y: min(max(page.y * zoomScale - point.y, 0), max(contentSize.height - bounds.height, 0))
        )
    }

    /// PKCanvasView recognizes the pinch but does not apply its scale, so this does.
    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
        let location = gesture.location(in: self)
        let point = CGPoint(x: location.x - bounds.minX, y: location.y - bounds.minY)
        switch gesture.state {
        case .began:
            pinched = pagePoint(at: point)
            // Moving both fingers already moves the page here.
            panGestureRecognizer.isEnabled = false
        case .changed:
            // The middle jumps when one of the fingers is lifted.
            if gesture.numberOfTouches == 2 { zoom(to: gesture.scale, keeping: pinched, at: point) }
        default:
            panGestureRecognizer.isEnabled = true
        }
    }
}

struct NoteCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    @Binding var formulas: [Formula]
    @Binding var selected: UUID?
    let pageSize: CGSize
    let pdf: URL?
    let tools: ToolSettings
    let fingerDraws: Bool
    let ref: CanvasRef

    func makeUIView(context: Context) -> PageCanvas {
        let canvas = PageCanvas()
        canvas.pageSize = pageSize
        canvas.drawing = drawing
        canvas.delegate = context.coordinator
        canvas.backgroundColor = .white
        canvas.overrideUserInterfaceStyle = .light
        canvas.contentSize = pageSize
        canvas.accessibilityIdentifier = "page"
        ref.view = canvas
        if let pdf, let pages = PDFPages(url: pdf) {
            canvas.opensFitted = true
            // The ink is drawn above the PDF, so the canvas itself must be transparent.
            canvas.isOpaque = false
            canvas.backgroundColor = .clear
            context.coordinator.addBackground(PDFBackground(pages: pages), to: canvas)
        }
        context.coordinator.addTextLayer(to: canvas)
        return canvas
    }

    func updateUIView(_ canvas: PageCanvas, context: Context) {
        context.coordinator.parent = self
        canvas.drawingPolicy = fingerDraws ? .anyInput : .pencilOnly
        // Setting the tool again would interrupt a stroke in progress.
        if context.coordinator.shownTools != tools {
            context.coordinator.shownTools = tools
            canvas.tool = tools.tool
        }
        context.coordinator.showTexts()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate, UIGestureRecognizerDelegate {
        var parent: NoteCanvas
        var shownTools: ToolSettings?
        private var background: PDFBackground?
        private var labels: [UUID: UILabel] = [:]
        private let layer: TextLayer
        private let outline = SelectionOutline()
        private let tap = UITapGestureRecognizer()
        private let pan = UIPanGestureRecognizer()
        /// The text under the finger as it was when the finger landed.
        private var grabbed: (formula: Formula, resizing: Bool)?
        /// The same text at the finger's position. Saved only when the finger lifts,
        /// because every change to the note writes its file.
        private var dragged: Formula?

        init(parent: NoteCanvas) {
            self.parent = parent
            layer = TextLayer(frame: CGRect(origin: .zero, size: parent.pageSize))
        }

        func addBackground(_ view: PDFBackground, to canvas: PKCanvasView) {
            pinToOrigin(view)
            background = view
            canvas.insertSubview(view, at: 0)
        }

        /// Scaling then keeps the top left corner in place.
        private func pinToOrigin(_ view: UIView) {
            view.layer.anchorPoint = .zero
            view.layer.position = .zero
        }

        /// The canvas only zooms the ink. The PDF and the texts have to follow.
        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            let scale = scrollView.zoomScale
            background?.transform = CGAffineTransform(scaleX: scale, y: scale)
            layer.transform = CGAffineTransform(scaleX: scale, y: scale)
            scrollView.accessibilityValue = "\(Int((scale * 100).rounded()))%"
        }

        /// The texts live in a layer above the ink that only takes touches on a text, so
        /// everywhere else the canvas scrolls and draws as before.
        func addTextLayer(to canvas: PKCanvasView) {
            layer.takesTouch = { [weak self] in self?.text(at: $0) != nil }
            tap.addTarget(self, action: #selector(tapped))
            pan.addTarget(self, action: #selector(panned))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            layer.addGestureRecognizer(tap)
            layer.addGestureRecognizer(pan)
            pinToOrigin(layer)
            canvas.addSubview(layer)
            canvas.panGestureRecognizer.require(toFail: pan)
        }

        /// Remembers the text here, because the finger may have left the handle once the drag is recognized.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // A second finger must not replace the text that is being dragged.
            if gesture.numberOfTouches == 0 { grabbed = text(at: touch.location(in: layer)) }
            return true
        }

        /// The topmost text at a point on the page, and whether the point is on its resize handle.
        private func text(at point: CGPoint) -> (formula: Formula, resizing: Bool)? {
            let placed = parent.formulas.filter { $0.ink != nil }
            if let formula = placed.first(where: { $0.id == parent.selected }), let frame = formula.layout?.frame {
                let corner = SelectionOutline.frame(around: frame)
                if hypot(point.x - corner.maxX, point.y - corner.maxY) <= 22 / layer.transform.a { return (formula, true) }
            }
            let hit = placed.last { $0.layout?.frame.insetBy(dx: -6, dy: -6).contains(point) == true }
            return hit.map { ($0, false) }
        }

        @objc private func tapped() {
            let id = text(at: tap.location(in: layer))?.formula.id
            parent.selected = id == parent.selected ? nil : id
        }

        @objc private func panned() {
            let distance = pan.translation(in: layer)
            if pan.state == .began { parent.selected = grabbed?.formula.id }
            guard let grabbed, let size = grabbed.formula.layout?.frame.size else { return }
            var formula = grabbed.formula
            if grabbed.resizing {
                formula.scaleText(by: max(1 + (distance.x + distance.y) / (size.width + size.height), 0.1))
            } else {
                formula.moveText(by: CGSize(width: distance.x, height: distance.y), on: parent.pageSize)
            }
            switch pan.state {
            case .began, .changed:
                dragged = formula
            case .ended:
                if let index = parent.formulas.firstIndex(where: { $0.id == formula.id }) {
                    parent.formulas[index] = formula
                }
                fallthrough
            default:
                self.grabbed = nil
                dragged = nil
            }
            showTexts()
        }

        /// The layer is part of the canvas, so the texts scroll with the ink.
        func showTexts() {
            let formulas = parent.formulas.map { $0.id == dragged?.id ? dragged ?? $0 : $0 }
            for (id, label) in labels where !formulas.contains(where: { $0.id == id && $0.ink != nil }) {
                label.removeFromSuperview()
                labels[id] = nil
            }
            outline.removeFromSuperview()
            for formula in formulas {
                guard let layout = formula.layout else { continue }
                let label = labels[formula.id] ?? UILabel()
                if label.superview == nil {
                    label.numberOfLines = 0
                    label.textColor = .black
                    layer.addSubview(label)
                    labels[formula.id] = label
                }
                label.text = formula.text
                label.font = formula.font(size: layout.fontSize)
                label.frame = layout.frame
                if formula.id == parent.selected {
                    outline.frame = SelectionOutline.frame(around: layout.frame)
                    layer.addSubview(outline)
                }
            }
        }

        func canvasViewDrawingDidChange(_ canvas: PKCanvasView) {
            parent.drawing = canvas.drawing
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            parent.selected = nil
        }

        func canvasViewDidBeginUsingTool(_ canvas: PKCanvasView) {
            parent.selected = nil
            // Closes the keyboard when a text field had the focus.
            canvas.becomeFirstResponder()
        }
    }
}

/// Passes every touch through to the canvas, except on a text.
// shortcut: also takes a Pencil that starts on a text, UIKit does not tell the touch type this early
final class TextLayer: UIView {
    var takesTouch: (CGPoint) -> Bool = { _ in false }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        takesTouch(point)
    }
}

/// The frame around the selected text, with a resize handle in its bottom right corner.
final class SelectionOutline: UIView {
    static func frame(around text: CGRect) -> CGRect { text.insetBy(dx: -8, dy: -8) }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        isUserInteractionEnabled = false
        layer.borderWidth = 1
        layer.borderColor = UIColor.systemBlue.cgColor
        let handle = UIView(frame: CGRect(x: 31, y: 31, width: 18, height: 18))
        handle.backgroundColor = .systemBlue
        handle.layer.cornerRadius = 9
        handle.autoresizingMask = [.flexibleLeftMargin, .flexibleTopMargin]
        addSubview(handle)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

extension PKDrawing {
    /// PNG of one area on white, sized for the recognition model.
    @MainActor
    func png(of area: CGRect) -> Data {
        let scale = 1600 / max(area.width, area.height)
        let page = CGRect(x: 0, y: 0, width: area.width * scale, height: area.height * scale)
        var ink = UIImage()
        // Without the light trait PencilKit inverts black ink in dark mode.
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = image(from: area, scale: scale)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: page.size, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(page)
            ink.draw(in: page)
        }
    }
}
