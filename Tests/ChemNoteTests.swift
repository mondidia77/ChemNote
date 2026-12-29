import PencilKit
import SwiftUI
import XCTest
@testable import ChemNote

@MainActor
final class ChemNoteTests: XCTestCase {
    func testReadsTheAnswerOfEveryProvider() throws {
        let claude = #"{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":""},{"type":"text","text":"{\"formulas\":[\"H₂SO₄\"]}"}]}"#
        let gemini = #"{"status":"completed","steps":[{"type":"thought","signature":"x"},{"type":"model_output","content":[{"type":"text","text":"{\"formulas\":[\"H₂SO₄\"]}"}]}]}"#
        let openAI = #"{"status":"completed","output":[{"type":"reasoning","summary":[]},{"type":"message","content":[{"type":"output_text","text":"{\"formulas\":[\"H₂SO₄\"]}"}]}]}"#
        XCTAssertEqual(try parseFormulas(Data(claude.utf8), from: .claude), ["H₂SO₄"])
        XCTAssertEqual(try parseFormulas(Data(gemini.utf8), from: .gemini), ["H₂SO₄"])
        XCTAssertEqual(try parseFormulas(Data(openAI.utf8), from: .openAI), ["H₂SO₄"])
    }

    func testReportsRefusalsAndServerErrors() {
        XCTAssertThrowsError(try parseFormulas(Data(#"{"stop_reason":"refusal","content":[]}"#.utf8), from: .claude))
        XCTAssertEqual(serverMessage(Data(#"{"error":{"message":"bad key"}}"#.utf8)), "bad key")
        XCTAssertEqual(serverMessage(Data(#"[{"error":{"code":400,"message":"bad key"}}]"#.utf8)), "bad key")
    }

    func testReplacedTextMovesResizesAndRestoresTheInk() throws {
        var note = sampleNote()
        let id = note.formulas[0].id
        note.placeText(id)
        XCTAssertEqual(note.drawing.strokes.count, 1)
        XCTAssertEqual(note.formulas[0].ink?.strokes.count, 1)

        let before = try XCTUnwrap(note.formulas[0].layout)
        note.formulas[0].scaleText(by: 2)
        note.formulas[0].moveText(by: CGSize(width: 30, height: -9999))
        let after = try XCTUnwrap(note.formulas[0].layout)
        XCTAssertEqual(after.fontSize, before.fontSize * 2, accuracy: 0.01)
        XCTAssertEqual(after.frame.origin, CGPoint(x: 30, y: 0))

        note.formulas[0].fontName = "Courier-Bold"
        note = try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(note))
        XCTAssertEqual(note.formulas[0].font(size: 20).fontName, "Courier-Bold")
        XCTAssertNotEqual(note.formulas[0].layout?.frame.width, after.frame.width)
        note.formulas[0].fontName = "No such font"
        XCTAssertEqual(note.formulas[0].font(size: 20), .systemFont(ofSize: 20))

        note.restoreInk(id)
        XCTAssertEqual(note.drawing.strokes.count, 2)
        XCTAssertNil(note.formulas[0].layout)
    }

    func testOpensNotesSavedBeforeReplacingExisted() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","text":"H₂O"}"#
        XCTAssertNil(try JSONDecoder().decode(Formula.self, from: Data(old.utf8)).area)
    }

    func testRendersTheSelectedArea() throws {
        let png = sampleNote().drawing.png(of: CGRect(x: 0, y: 0, width: 100, height: 50))
        let image = try XCTUnwrap(UIImage(data: png))
        XCTAssertEqual(image.size, CGSize(width: 1600, height: 800))
    }

    /// Puts the real editor on screen, which creates the canvas and the tool picker.
    func testEditorShowsReplacedText() throws {
        var note = sampleNote()
        note.placeText(note.formulas[0].id)
        let scene = try XCTUnwrap(waitFor { UIApplication.shared.connectedScenes.first as? UIWindowScene })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: NavigationStack { NoteEditor(note: .constant(note)) })
        window.makeKeyAndVisible()

        let canvas = try XCTUnwrap(waitFor { self.find(PKCanvasView.self, in: window) })
        XCTAssertEqual(canvas.drawing.strokes.count, 1)
        XCTAssertNotNil(waitFor { self.find(TextLayer.self, in: canvas)?.subviews.first { ($0 as? UILabel)?.text == "H₂O" } })
    }

    /// One stroke inside the converted area and one outside it.
    private func sampleNote() -> Note {
        func stroke(at x: CGFloat) -> PKStroke {
            let points = (0..<4).map { step in
                PKStrokePoint(
                    location: CGPoint(x: x + CGFloat(step) * 3, y: 25), timeOffset: Double(step) * 0.01,
                    size: CGSize(width: 2, height: 2), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }
            return PKStroke(
                ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
        }
        return Note(
            drawing: PKDrawing(strokes: [stroke(at: 40), stroke(at: 300)]),
            formulas: [Formula(text: "H₂O", area: CGRect(x: 0, y: 0, width: 100, height: 50))])
    }

    private func waitFor<T>(_ value: () -> T?) -> T? {
        for _ in 0..<100 {
            if let found = value() { return found }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        return nil
    }

    private func find<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let match = view as? T { return match }
        return view.subviews.lazy.compactMap { self.find(type, in: $0) }.first
    }
}
