import SwiftUI
import PencilKit

/// Lets the editor read the scroll position of the live canvas.
final class CanvasRef {
    weak var view: PKCanvasView?
}

struct NoteCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    let formulas: [Formula]
    let ref: CanvasRef

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.drawing = drawing
        canvas.delegate = context.coordinator
        canvas.backgroundColor = .white
        canvas.overrideUserInterfaceStyle = .light
        canvas.contentSize = notePageSize
        ref.view = canvas

        let picker = context.coordinator.picker
        picker.addObserver(canvas)
        picker.setVisible(true, forFirstResponder: canvas)
        // The canvas can only become first responder once it is in a window.
        DispatchQueue.main.async { canvas.becomeFirstResponder() }
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.drawing = $drawing
        context.coordinator.showTexts(formulas, on: canvas)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(drawing: $drawing)
    }

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var drawing: Binding<PKDrawing>
        // The standard tools, with an eraser that starts out removing whole strokes.
        let picker = PKToolPicker(toolItems: PKToolPicker.defaultToolItems.map { item -> PKToolPickerItem in
            item is PKToolPickerEraserItem ? PKToolPickerEraserItem(type: .vector) : item
        })
        private var labels: [UUID: UILabel] = [:]

        init(drawing: Binding<PKDrawing>) {
            self.drawing = drawing
        }

        /// Labels are subviews of the canvas, so they scroll with the ink.
        func showTexts(_ formulas: [Formula], on canvas: PKCanvasView) {
            for (id, label) in labels where !formulas.contains(where: { $0.id == id && $0.ink != nil }) {
                label.removeFromSuperview()
                labels[id] = nil
            }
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
                label.font = .systemFont(ofSize: layout.fontSize)
                label.frame = layout.frame
            }
        }

        func canvasViewDrawingDidChange(_ canvas: PKCanvasView) {
            drawing.wrappedValue = canvas.drawing
        }

        // Brings the tool picker back after a text field took the focus.
        func canvasViewDidBeginUsingTool(_ canvas: PKCanvasView) {
            canvas.becomeFirstResponder()
        }
    }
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
