import PencilKit
import SwiftUI
import XCTest
@testable import ChemNote

@MainActor
final class ChemNoteTests: XCTestCase {
    func testReadsTheAnswerOfEveryProvider() throws {
        let claude = #"{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":""},{"type":"text","text":"{\"lines\":[\"H₂SO₄\"]}"}]}"#
        let gemini = #"{"status":"completed","steps":[{"type":"thought","signature":"x"},{"type":"model_output","content":[{"type":"text","text":"{\"lines\":[\"H₂SO₄\"]}"}]}]}"#
        let openAI = #"{"status":"completed","output":[{"type":"reasoning","summary":[]},{"type":"message","content":[{"type":"output_text","text":"{\"lines\":[\"H₂SO₄\"]}"}]}]}"#
        XCTAssertEqual(try parseLines(Data(claude.utf8), from: .claude), ["H₂SO₄"])
        XCTAssertEqual(try parseLines(Data(gemini.utf8), from: .gemini), ["H₂SO₄"])
        XCTAssertEqual(try parseLines(Data(openAI.utf8), from: .openAI), ["H₂SO₄"])
    }

    func testReportsRefusalsAndServerErrors() {
        XCTAssertThrowsError(try parseLines(Data(#"{"stop_reason":"refusal","content":[]}"#.utf8), from: .claude))
        XCTAssertEqual(serverMessage(Data(#"{"error":{"message":"bad key"}}"#.utf8)), "bad key")
        XCTAssertEqual(serverMessage(Data(#"[{"error":{"code":400,"message":"bad key"}}]"#.utf8)), "bad key")
    }

    func testTriesOtherModelsOnlyWhileTheServerIsBusy() async throws {
        var asked: [String] = []
        let answer = try await firstAnswer(from: .gemini, firstDelay: 0) { model in
            asked.append(model)
            return model == "gemini-3.8-flash" ? (Data("ok".utf8), 200) : (Data(), 503)
        }
        XCTAssertEqual(answer, Data("ok".utf8))
        XCTAssertEqual(asked, ["gemini-helium", "gemini-helium", "gemini-3.8-flash"])

        for (status, attempts) in [(503, 4), (403, 1)] {
            asked = []
            do {
                _ = try await firstAnswer(from: .gemini, firstDelay: 0) { model in
                    asked.append(model)
                    return (Data(#"{"error":{"message":"no"}}"#.utf8), status)
                }
                XCTFail("must throw")
            } catch {
                XCTAssertEqual(error.localizedDescription, "Gemini 오류 \(status): no")
            }
            XCTAssertEqual(asked.count, attempts)
        }
    }

    func testReplacedTextMovesResizesAndRestoresTheInk() throws {
        var note = sampleNote()
        let id = note.formulas[0].id
        note.placeText(id)
        XCTAssertEqual(note.drawing.strokes.count, 1)
        XCTAssertEqual(note.formulas[0].ink?.strokes.count, 1)

        let before = try XCTUnwrap(note.formulas[0].layout)
        note.formulas[0].scaleText(by: 2)
        note.formulas[0].moveText(by: CGSize(width: 30, height: -9999), on: note.size)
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

    func testImportsAPDFAndDeletesItWithItsNote() throws {
        let file = URL.temporaryDirectory.appending(path: "Two pages.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 700, height: 1000)).writePDF(to: file) {
            $0.beginPage()
            $0.beginPage()
        }
        let store = NoteStore()
        let id = try XCTUnwrap(store.importPDF(file))
        let note = try XCTUnwrap(NoteStore().notes.first { $0.id == id })
        XCTAssertEqual(note.title, "Two pages")
        XCTAssertEqual(note.size, CGSize(width: 1400, height: 4016))
        store.delete(note)
        XCTAssertFalse(FileManager.default.fileExists(atPath: note.pdfURL.path))

        try Data("not a PDF".utf8).write(to: file)
        XCTAssertNil(store.importPDF(file))
        XCTAssertNotNil(store.error)
    }

    func testEveryToolCanBeBuiltAndIsRemembered() throws {
        var settings = ToolSettings()
        for kind in ToolSettings.Kind.allCases {
            settings.kind = kind
            for width in 0..<3 {
                settings.width = width
                _ = settings.tool
            }
        }
        settings.kind = .pen
        settings.width = 1
        settings.points = 9
        XCTAssertEqual((settings.tool as? PKInkingTool)?.width ?? 0, 9, accuracy: 0.01)
        settings.kind = .highlighter
        settings.color = Color(hex: 0x12AB9F).hex
        XCTAssertEqual(settings.color, 0x12AB9F)
        XCTAssertEqual(settings.penColor, 0)
        XCTAssertEqual(try JSONDecoder().decode(ToolSettings.self, from: JSONEncoder().encode(settings)), settings)
    }

    func testPencilWritingOnTheEmptyPageStartsAText() throws {
        let old = ToolSettings.load()
        defer { old.save() }
        var tools = ToolSettings()
        tools.kind = .text
        tools.save()
        let store = NoteStore()
        let id = store.add()
        let note = try XCTUnwrap(store.notes.first { $0.id == id })
        defer { store.delete(note) }
        let scene = try XCTUnwrap(waitFor { UIApplication.shared.connectedScenes.first as? UIWindowScene })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: NavigationStack { NoteEditor(note: store.binding(for: note)) })
        window.makeKeyAndVisible()
        let canvas = try XCTUnwrap(waitFor { self.find(PKCanvasView.self, in: window) })
        let layer = try XCTUnwrap(waitFor { self.find(TextLayer.self, in: canvas) })
        let coordinator = try XCTUnwrap(canvas.delegate as? NoteCanvas.Coordinator)
        let interaction = try XCTUnwrap(layer.interactions.first { $0 is UIIndirectScribbleInteraction<NoteCanvas.Coordinator> })
        XCTAssertFalse(canvas.drawingGestureRecognizer.isEnabled)

        func element(at point: CGPoint) -> UUID? {
            var found: [UUID] = []
            coordinator.indirectScribbleInteraction(
                interaction, requestElementsIn: CGRect(origin: point, size: CGSize(width: 30, height: 20))) { found = $0 }
            return found.first
        }
        func write(_ text: String, at point: CGPoint) throws {
            let target = try XCTUnwrap(element(at: point))
            var input: UITextView?
            coordinator.indirectScribbleInteraction(interaction, focusElementIfNeeded: target, referencePoint: point) {
                input = $0 as? UITextView
            }
            try XCTUnwrap(input).insertText(text)
        }
        func texts() -> [String] { store.notes.first { $0.id == id }?.formulas.map(\.text) ?? [] }
        try write("물", at: CGPoint(x: 100, y: 100))
        // Beside the text that is being written it continues, far away it starts another one.
        try write(" H", at: CGPoint(x: 160, y: 140))
        XCTAssertEqual(texts(), ["물 H"])
        try write("b", at: CGPoint(x: 100, y: 500))
        XCTAssertEqual(texts(), ["물 H", "b"])
        // Deleting everything removes a typed text.
        let input = try XCTUnwrap(find(UITextView.self, in: layer))
        input.deleteBackward()
        input.resignFirstResponder()
        XCTAssertEqual(texts(), ["물 H"])
    }

    func testOnlyAnEmptyLastPageCanBeRemoved() {
        var note = sampleNote()
        XCTAssertEqual(note.size, notePageSize)
        XCTAssertFalse(note.canRemoveLastPage)
        note.pageCount = 1
        XCTAssertEqual(note.size.height, 1980)
        XCTAssertFalse(note.canRemoveLastPage)
        note.pageCount = 2
        XCTAssertEqual(note.size.height, 3976)
        XCTAssertTrue(note.canRemoveLastPage)
        note.formulas.append(Formula(text: "x", ink: PKDrawing(), origin: CGPoint(x: 0, y: 2100), fontSize: 20))
        XCTAssertFalse(note.canRemoveLastPage)
    }

    func testLassoPicksStrokesAndConvertsOnlyThose() throws {
        var note = sampleNote()
        let ring = [CGPoint(x: 20, y: 0), CGPoint(x: 80, y: 0), CGPoint(x: 80, y: 60), CGPoint(x: 20, y: 60), CGPoint(x: 21, y: 2)]
        XCTAssertEqual(note.drawing.strokes(inside: lassoShape(ring, isRectangle: false)), [0])
        XCTAssertEqual(note.drawing.strokes(inside: lassoShape([CGPoint(x: 250, y: 0), CGPoint(x: 350, y: 60)], isRectangle: true)), [1])
        XCTAssertEqual(note.drawing.strokes(inside: lassoShape([CGPoint(x: 100, y: 0), CGPoint(x: 200, y: 60)], isRectangle: true)), [])

        // The second stroke is in the same area but was not picked.
        note.formulas = [Formula(
            text: "x", area: CGRect(x: 0, y: 0, width: 400, height: 50), strokes: [note.drawing.strokes[0].path.creationDate])]
        note = try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(note))
        note.drawing.strokes[1].path = PKStrokePath(
            controlPoints: Array(note.drawing.strokes[1].path), creationDate: Date(timeIntervalSinceNow: 60))
        note.placeText(note.formulas[0].id)
        XCTAssertEqual(note.drawing.strokes.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(note.drawing.strokes.first).renderBounds.minX, 200)
    }

    func testArrangesPagesAndExportsThem() throws {
        var note = sampleNote()
        note.title = "a/b"
        note.paper = .grid
        note.pageCount = 3
        note.placeText(note.formulas[0].id)
        note.arrangePages([1, 2, 0])
        let top = note.pageFrames[2].minY
        XCTAssertEqual(try XCTUnwrap(note.drawing.strokes.first).renderBounds.midY, top + 25, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(note.formulas[0].area).minY, top)
        XCTAssertEqual(try XCTUnwrap(note.formulas[0].ink?.strokes.first).renderBounds.midY, top + 25, accuracy: 1)
        note.arrangePages([0, 0, 1])
        XCTAssertEqual(try XCTUnwrap(note.formulas[0].area).minY, top)

        let file = try note.writePDF()
        XCTAssertEqual(file.lastPathComponent, "a-b.pdf")
        let pdf = try XCTUnwrap(PDFPages(url: file))
        XCTAssertEqual(pdf.frames.count, 3)
        let page = pdf.frames[2]
        let picture = XCTAttachment(image: UIGraphicsImageRenderer(size: CGSize(width: 700, height: 300)).image {
            $0.cgContext.translateBy(x: 0, y: -page.minY)
            pdf.draw(page, in: $0.cgContext)
        })
        picture.name = "x1 exported page"
        picture.lifetime = .keepAlways
        add(picture)
        XCTAssertNotNil(note.thumbnail(of: 2))
        XCTAssertNil(note.thumbnail(of: 3))
    }

    func testArrangesThePagesOfAPDF() throws {
        let file = URL.temporaryDirectory.appending(path: "Mixed.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 700, height: 1000)).writePDF(to: file) {
            $0.beginPage()
            $0.beginPage(withBounds: CGRect(x: 0, y: 0, width: 700, height: 350), pageInfo: [:])
        }
        let store = NoteStore()
        let id = try XCTUnwrap(store.importPDF(file))
        var note = try XCTUnwrap(store.notes.first { $0.id == id })
        defer { store.delete(note) }
        XCTAssertEqual(note.pageFrames.map(\.height), [2000, 700])
        note.arrangePages([1, 0])
        XCTAssertEqual(note.pageFrames.map(\.height), [700, 2000])
        note.arrangePages([1, 0])
        XCTAssertEqual(note.pdfOrder, [0, 1])
    }

    func testSelectsTheTextOfAPDFAndCapturesIt() throws {
        let file = URL.temporaryDirectory.appending(path: "Text.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 700, height: 1000)).writePDF(to: file) { context in
            for word in ["Benzene", "Toluene"] {
                context.beginPage()
                (word as NSString).draw(at: CGPoint(x: 100, y: 100), withAttributes: [.font: UIFont.systemFont(ofSize: 40)])
            }
        }
        // A note is twice as wide as this PDF. The second page is shown first.
        let pages = try XCTUnwrap(PDFPages(url: file, order: [1, 0]))
        let first = try XCTUnwrap(pages.text(from: CGPoint(x: 190, y: 240), to: CGPoint(x: 700, y: 250)))
        XCTAssertEqual(first.text.trimmingCharacters(in: .whitespacesAndNewlines), "Toluene")
        XCTAssertTrue(CGRect(x: 180, y: 180, width: 400, height: 130).contains(try XCTUnwrap(first.lines.first)))
        let second = try XCTUnwrap(pages.text(from: CGPoint(x: 190, y: 2256), to: CGPoint(x: 700, y: 2266)))
        XCTAssertEqual(second.text.trimmingCharacters(in: .whitespacesAndNewlines), "Benzene")

        let store = NoteStore()
        let id = try XCTUnwrap(store.importPDF(file))
        let note = try XCTUnwrap(store.notes.first { $0.id == id })
        defer { store.delete(note) }
        let capture = XCTAttachment(image: note.capture(CGRect(x: 180, y: 180, width: 400, height: 130)))
        capture.name = "x2 capture"
        capture.lifetime = .keepAlways
        add(capture)
        XCTAssertEqual(note.capture(CGRect(x: 0, y: 0, width: 400, height: 100)).size, CGSize(width: 1200, height: 300))
    }

    func testFoldersKeepTheirNotes() throws {
        let store = NoteStore()
        let folder = Folder(name: "화학")
        store.save(folder)
        let id = store.add(in: folder.id)
        let opened = NoteStore()
        XCTAssertEqual(opened.folders.first { $0.id == folder.id }?.name, "화학")
        XCTAssertEqual(opened.notes(in: folder.id).map(\.id), [id])
        XCTAssertFalse(opened.notes(in: nil).contains { $0.id == id })
        opened.delete(folder)
        let note = try XCTUnwrap(opened.notes(in: nil).first { $0.id == id })
        opened.delete(note)
        XCTAssertNil(opened.error)
    }

    func testHandsWritingToAnotherAppAndCleansTheAnswer() throws {
        let png = sampleNote().drawing.png(of: CGRect(x: 0, y: 0, width: 100, height: 50))
        let image = try XCTUnwrap(UIImage(data: Handoff(png: png, area: .zero).image))
        XCTAssertEqual(image.size, CGSize(width: 1600, height: 1060))
        XCTAssertEqual(Handoff.clean("```text\n물은 H₂O\n2H₂ + O₂\n```\n"), "물은 H₂O\n2H₂ + O₂")
    }

    func testKeepsToolSettingsOfOlderVersions() throws {
        let old = #"{"kind":"pen","penType":"com.apple.ink.pencil","penColor":255,"penWidth":2,"highlighterColor":1,"highlighterWidth":0,"erasesStrokes":false}"#
        let settings = try XCTUnwrap(ToolSettings.decode(Data(old.utf8)))
        XCTAssertEqual(settings.penColor, 255)
        XCTAssertEqual(settings.penWidths, ToolSettings().penWidths)
    }

    func testTypedTextWrapsAndKeepsItsLinesWhenResized() throws {
        var typed = Formula(
            text: "one two three four five six", ink: PKDrawing(), origin: CGPoint(x: 50, y: 60), fontSize: 20, wrapWidth: 120)
        let before = try XCTUnwrap(typed.layout?.frame)
        XCTAssertEqual(before.origin, CGPoint(x: 50, y: 60))
        XCTAssertLessThanOrEqual(before.width, 120)
        XCTAssertGreaterThan(before.height, 40)
        typed.scaleText(by: 2)
        XCTAssertEqual(typed.wrapWidth, 240)
        XCTAssertEqual(try XCTUnwrap(typed.layout?.frame.height), before.height * 2, accuracy: 6)
        XCTAssertFalse(typed.isBlankTyping)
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
