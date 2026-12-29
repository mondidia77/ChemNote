import PencilKit
import XCTest

/// Drives the real app with a finger. The simulator has no Pencil, so a finger also draws there.
@MainActor
final class TouchTests: XCTestCase {
    func testFingerMovesAndResizesText() throws {
        continueAfterFailure = false
        let note = Note(formulas: [
            Formula(text: "H₂O", area: CGRect(x: 100, y: 100, width: 200, height: 60), ink: PKDrawing())
        ])
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(note), as: UTF8.self)
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        app.staticTexts["새 노트"].firstMatch.tap()

        let page = app.descendants(matching: .any)["page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            page.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
        }
        // One menu in the formula list, a second one in the toolbar while a text is selected.
        let menus = app.buttons.matching(NSPredicate(format: "label == %@", "글꼴과 크기"))
        func expectSelection(_ isSelected: Bool, _ step: String) {
            let shown = expectation(for: NSPredicate(format: "count == %d", isSelected ? 2 : 1), evaluatedWith: menus)
            let result = XCTWaiter().wait(for: [shown], timeout: 5)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = step
            shot.lifetime = .keepAlways
            add(shot)
            XCTAssertEqual(result, .completed, step)
        }

        expectSelection(false, "1 opened")
        point(130, 130).press(forDuration: 0.05, thenDragTo: point(330, 250))
        expectSelection(true, "2 moved")
        point(330, 250).tap()
        expectSelection(false, "3 deselected")
        point(330, 250).tap()
        expectSelection(true, "4 selected at the new place")

        let frame = try XCTUnwrap(note.formulas[0].layout?.frame).offsetBy(dx: 200, dy: 120)
        point(frame.maxX + 8, frame.maxY + 8)
            .press(forDuration: 0.05, thenDragTo: point(frame.maxX + 88, frame.maxY + 88))
        expectSelection(true, "5 resized")
        // Drawing deselects too.
        point(60, 300).press(forDuration: 0.05, thenDragTo: point(200, 320))
        expectSelection(false, "5 drew beside it")
        // Outside the old size, inside the new one.
        point(frame.maxX + 40, frame.maxY + 30).tap()
        expectSelection(true, "6 selected at the new size")

        menus.firstMatch.tap()
        app.buttons["글꼴 선택"].tap()
        sleep(3)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "7 fonts"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testPDFZoomToolsRenameAndSettings() throws {
        continueAfterFailure = false
        let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 700, height: 500)).pdfData { context in
            for page in 1...2 {
                context.beginPage()
                UIColor.red.setStroke()
                UIBezierPath(rect: CGRect(x: 100, y: 100, width: 200, height: 100)).stroke()
                ("Page \(page)" as NSString).draw(at: CGPoint(x: 110, y: 110), withAttributes: [.font: UIFont.systemFont(ofSize: 40)])
            }
        }
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_PDF"] = pdf.base64EncodedString()
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        func shoot(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        app.staticTexts["Sample"].firstMatch.tap()
        let page = app.descendants(matching: .any)["page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            page.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
        }
        // Underlines the top edge of the red box, which must stay under the ink when zooming.
        let scale = page.frame.width / 700
        point(100 * scale, 100 * scale).press(forDuration: 0.05, thenDragTo: point(300 * scale, 100 * scale))
        sleep(1)
        shoot("a PDF with ink")

        app.buttons["형광펜"].tap()
        app.buttons["굵게"].tap()
        point(110 * scale, 135 * scale).press(forDuration: 0.05, thenDragTo: point(260 * scale, 135 * scale))
        shoot("b highlighter")
        func percent() -> Int { Int((page.value as? String ?? "").dropLast()) ?? 0 }
        let fitted = percent()
        XCTAssertGreaterThan(fitted, 0)
        page.pinch(withScale: 2, velocity: 2)
        sleep(2)
        shoot("c pinched")
        let pinched = percent()
        XCTAssertGreaterThan(pinched, fitted + 20)
        app.buttons["확대/축소"].firstMatch.tap()
        app.buttons["확대"].firstMatch.tap()
        sleep(1)
        shoot("c zoomed further")
        XCTAssertGreaterThan(percent(), pinched + 20)
        app.buttons["확대/축소"].firstMatch.tap()
        app.buttons["너비에 맞추기"].tap()
        sleep(1)
        XCTAssertEqual(percent(), fitted)
        app.buttons["지우개"].tap()
        point(200 * scale, 60 * scale).press(forDuration: 0.05, thenDragTo: point(200 * scale, 120 * scale))
        shoot("d fitted, pen line erased")
        app.buttons["실행 취소"].tap()
        sleep(1)
        shoot("e erasing undone")

        app.staticTexts["Sample"].firstMatch.press(forDuration: 1.2)
        app.buttons["이름 변경"].firstMatch.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(" 2")
        app.alerts.buttons["저장"].tap()
        XCTAssertTrue(app.staticTexts["Sample 2"].waitForExistence(timeout: 5))

        app.buttons["설정"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["인식 서비스"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        shoot("f settings")
        app.buttons["완료"].tap()
        app.buttons["펜"].firstMatch.tap()
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        shoot("g portrait")
    }
}
