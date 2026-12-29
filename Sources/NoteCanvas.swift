import SwiftUI
import PencilKit

/// Lets the editor read the scroll position of the live canvas.
final class CanvasRef {
    weak var view: PKCanvasView?
}

func trace(_ text: String) { NSLog("TRACE %@", text) }
func brief(_ g: UIGestureRecognizer) -> String { "\(type(of: g))(\(g.name ?? "-")) on \(g.view.map { "\(type(of: $0))" } ?? "nil") state \(g.state.rawValue)" }
final class TracingCanvas: PKCanvasView {
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        let ok = super.gestureRecognizerShouldBegin(g); trace("view shouldBegin \(ok) \(brief(g))"); return ok
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let v = super.hitTest(point, with: event); trace("hitTest \(point) -> \(v.map { "\(type(of: $0))" } ?? "nil")"); return v
    }
}

struct NoteCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    @Binding var formulas: [Formula]
    @Binding var selected: UUID?
    let ref: CanvasRef

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = TracingCanvas()
        canvas.drawing = drawing
        canvas.delegate = context.coordinator
        canvas.backgroundColor = .white
        canvas.overrideUserInterfaceStyle = .light
        canvas.contentSize = notePageSize
        canvas.accessibilityIdentifier = "page"
        ref.view = canvas
        context.coordinator.addGestures(to: canvas)

        let picker = context.coordinator.picker
        picker.addObserver(canvas)
        picker.setVisible(true, forFirstResponder: canvas)
        // The canvas can only become first responder once it is in a window.
        DispatchQueue.main.async { canvas.becomeFirstResponder() }
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.showTexts(on: canvas)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate, UIGestureRecognizerDelegate {
        var parent: NoteCanvas
        // The standard tools, with an eraser that starts out removing whole strokes.
        let picker = PKToolPicker(toolItems: PKToolPicker.defaultToolItems.map { item -> PKToolPickerItem in
            item is PKToolPickerEraserItem ? PKToolPickerEraserItem(type: .vector) : item
        })
        private var labels: [UUID: UILabel] = [:]
        private let outline = SelectionOutline()
        private let tap = UITapGestureRecognizer()
        private let pan = UIPanGestureRecognizer()
        /// The text under the finger as it was when the drag began.
        private var grabbed: (formula: Formula, resizing: Bool)?
        /// The same text at the finger's position. Saved only when the finger lifts,
        /// because every change to the note writes its file.
        private var dragged: Formula?

        init(parent: NoteCanvas) {
            self.parent = parent
        }

        /// The gestures sit on the canvas and only accept fingers on a text, so the Pencil can
        /// still write over a text and a finger anywhere else scrolls or draws as before.
        func addGestures(to canvas: PKCanvasView) {
            tap.addTarget(self, action: #selector(tapped))
            pan.addTarget(self, action: #selector(panned))
            pan.maximumNumberOfTouches = 1
            canvas.panGestureRecognizer.addTarget(self, action: #selector(any))
            canvas.drawingGestureRecognizer.addTarget(self, action: #selector(any))
            for gesture in [tap, pan] {
                gesture.delegate = self
                gesture.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
                canvas.addGestureRecognizer(gesture)
                canvas.panGestureRecognizer.require(toFail: gesture)
                canvas.drawingGestureRecognizer.require(toFail: gesture)
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy o: UIGestureRecognizer) -> Bool { trace("relation \(brief(g)) / \(brief(o))"); return false }
        @objc func any(_ g: UIGestureRecognizer) { trace("fired \(brief(g))") }
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            trace("receive \(brief(gesture)) at \(touch.location(in: gesture.view)) type \(touch.type.rawValue) hit \(text(at: touch.location(in: gesture.view)) != nil) policy \((gesture.view as! PKCanvasView).drawingPolicy.rawValue)")
            if text(at: touch.location(in: gesture.view)) != nil {
                // Drops this touch from drawing. Later touches draw again.
                if let drawing = (gesture.view as? PKCanvasView)?.drawingGestureRecognizer, drawing.isEnabled {
                    drawing.isEnabled = false
                    DispatchQueue.main.async { drawing.isEnabled = true }
                }
                return true
            }
            // A tap beside the selected text deselects it.
            return gesture === tap && parent.selected != nil
        }

        /// The topmost text at a point on the page, and whether the point is on its resize handle.
        private func text(at point: CGPoint) -> (formula: Formula, resizing: Bool)? {
            let placed = parent.formulas.filter { $0.ink != nil }
            if let formula = placed.first(where: { $0.id == parent.selected }), let frame = formula.layout?.frame {
                let corner = SelectionOutline.frame(around: frame)
                if hypot(point.x - corner.maxX, point.y - corner.maxY) <= 22 { return (formula, true) }
            }
            let hit = placed.last { $0.layout?.frame.insetBy(dx: -12, dy: -12).contains(point) == true }
            return hit.map { ($0, false) }
        }

        @objc private func tapped() {
            parent.selected = text(at: tap.location(in: tap.view))?.formula.id
        }

        @objc private func panned() {
            guard let canvas = pan.view as? PKCanvasView else { return }
            trace("panned \(pan.state.rawValue) \(pan.location(in: canvas)) grabbed \(grabbed != nil)")
            let distance = pan.translation(in: canvas)
            if pan.state == .began {
                // The finger has already moved a little when the drag is recognized.
                let point = pan.location(in: canvas)
                grabbed = text(at: CGPoint(x: point.x - distance.x, y: point.y - distance.y))
                parent.selected = grabbed?.formula.id
            }
            guard let grabbed, let size = grabbed.formula.layout?.frame.size else { return }
            var formula = grabbed.formula
            if grabbed.resizing {
                formula.scaleText(by: max(1 + (distance.x + distance.y) / (size.width + size.height), 0.1))
            } else {
                formula.moveText(by: CGSize(width: distance.x, height: distance.y))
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
            showTexts(on: canvas)
        }

        /// Labels are subviews of the canvas, so they scroll with the ink.
        func showTexts(on canvas: PKCanvasView) {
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
                    canvas.addSubview(label)
                    labels[formula.id] = label
                }
                label.text = formula.text
                label.font = formula.font(size: layout.fontSize)
                label.frame = layout.frame
                if formula.id == parent.selected {
                    outline.frame = SelectionOutline.frame(around: layout.frame)
                    canvas.addSubview(outline)
                }
            }
        }

        func canvasViewDrawingDidChange(_ canvas: PKCanvasView) {
            parent.drawing = canvas.drawing
        }

        func canvasViewDidBeginUsingTool(_ canvas: PKCanvasView) {
            parent.selected = nil
            // Brings the tool picker back after a text field took the focus.
            canvas.becomeFirstResponder()
        }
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
