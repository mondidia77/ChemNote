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
}
