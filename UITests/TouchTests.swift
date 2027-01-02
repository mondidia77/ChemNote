import PencilKit
import XCTest

/// Drives the real app with a finger. The simulator has no Pencil, so a finger also draws there.
@MainActor
final class TouchTests: XCTestCase {
    func testFingerMovesAndResizesText() throws {
        continueAfterFailure = false
        let note = Note(formulas: [
            Formula(text: "H₂O", area: CGRect(x: 100, y: 100, width: 200, height: 60), ink: PKDrawing()),
            Formula(text: "low", area: CGRect(x: 420, y: 560, width: 200, height: 60), ink: PKDrawing())
        ])
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(note), as: UTF8.self)
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        app.buttons["note"].firstMatch.tap()

        let page = app.descendants(matching: .any)["page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            self.paperCorner(of: page).withOffset(CGVector(dx: x, dy: y))
        }
        // Shown in the toolbar while a text is selected.
        let menus = app.buttons.matching(NSPredicate(format: "label == %@", "글꼴과 크기"))
        func shoot(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        let restore = app.descendants(matching: .any)["필기로 되돌리기"].firstMatch
        func expectSelection(_ isSelected: Bool, _ step: String) {
            let shown = expectation(for: NSPredicate(format: "count == %d", isSelected ? 1 : 0), evaluatedWith: menus)
            let result = XCTWaiter().wait(for: [shown], timeout: 5)
            shoot(step)
            XCTAssertEqual(result, .completed, step)
        }

        expectSelection(false, "1 opened")
        point(130, 130).press(forDuration: 0.05, thenDragTo: point(330, 250))
        expectSelection(true, "2 moved")
        XCTAssertFalse(restore.exists)
        point(700, 400).press(forDuration: 0.05, thenDragTo: point(760, 420))
        expectSelection(false, "3 deselected")
        point(330, 250).tap()
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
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
    }

    func testShowsWarningsBelowConvertedFormulas() throws {
        continueAfterFailure = false
        let area = CGRect(x: 100, y: 100, width: 300, height: 60)
        var sentence = Formula(text: "Xx₂O", area: area)
        sentence.isSentence = true
        let note = Note(formulas: [sentence, Formula(text: "H₂ + O₂ → H₂O", area: area), Formula(text: "2H₂ + O₂ → 2H₂O", area: area)])
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(note), as: UTF8.self)
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        app.buttons["note"].firstMatch.tap()

        XCTAssertTrue(app.staticTexts["양쪽 원자 수가 다릅니다: O"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "없는 원소")).count, 0)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "f1 warning"
        shot.lifetime = .keepAlways
        add(shot)
        // It can still be put on the page.
        app.buttons.matching(identifier: "텍스트로 교체").element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["양쪽 원자 수가 다릅니다: O"].waitForNonExistence(timeout: 5))
        // A single result leaves no empty space below it.
        let replace = app.buttons.matching(identifier: "텍스트로 교체")
        replace.firstMatch.tap()
        sleep(1)
        XCTAssertEqual(replace.count, 1)
        XCTAssertGreaterThan(replace.firstMatch.frame.maxY, app.windows.firstMatch.frame.maxY - 60)
        let single = XCTAttachment(screenshot: app.screenshot())
        single.name = "f2 single result"
        single.lifetime = .keepAlways
        add(single)
    }

    /// The canvas hides the text view from the test, so the keyboard and the saved text are checked instead.
    func testDoubleTapEditsText() throws {
        continueAfterFailure = false
        let note = Note(formulas: [
            Formula(text: "H₂O", area: CGRect(x: 400, y: 60, width: 200, height: 60), ink: PKDrawing()),
            Formula(text: "low", area: CGRect(x: 420, y: 560, width: 200, height: 60), ink: PKDrawing())
        ])
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(note), as: UTF8.self)
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        app.buttons["note"].firstMatch.tap()
        let page = app.descendants(matching: .any)["page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            self.paperCorner(of: page).withOffset(CGVector(dx: x, dy: y))
        }
        func shoot(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        let keyboard = app.keyboards.firstMatch
        let restore = app.descendants(matching: .any)["필기로 되돌리기"].firstMatch
        let replace = app.buttons["텍스트로 교체"]
        func press(_ keys: String...) {
            for key in keys { keyboard.keys[key].firstMatch.tap() }
        }
        func expectText(_ text: String) {
            point(420, 90).tap()
            XCTAssertTrue(restore.waitForExistence(timeout: 5))
            restore.tap()
            XCTAssertTrue(replace.waitForExistence(timeout: 5))
            XCTAssertTrue(app.descendants(matching: .any)
                .matching(NSPredicate(format: "value == %@", text)).firstMatch.exists, text)
            replace.tap()
            XCTAssertTrue(replace.waitForNonExistence(timeout: 5))
        }

        // The menu of the first tap is still open when the double tap comes.
        point(420, 90).tap()
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        point(420, 90).doubleTap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        press("o", "k")
        sleep(1)
        shoot("t1 typed")
        point(200, 200).tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        sleep(1)
        shoot("t2 closed without a dot")
        expectText("H₂Ook")

        // Emptying a text keeps the old one.
        point(420, 90).doubleTap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        press("delete", "delete", "delete", "delete", "delete")
        point(200, 200).tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        expectText("H₂Ook")

        point(440, 590).doubleTap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        press("e", "r")
        sleep(1)
        shoot("t3 low text above the keyboard")
    }

    func testPenOptionsAndTextTool() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(Note()), as: UTF8.self)
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        app.buttons["note"].firstMatch.tap()
        let page = app.descendants(matching: .any)["page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            self.paperCorner(of: page).withOffset(CGVector(dx: x, dy: y))
        }
        func shoot(_ name: String) {
            sleep(1)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        let fountain = app.buttons["만년필"].firstMatch
        XCTAssertFalse(fountain.exists)
        app.buttons["빨강"].tap()
        app.buttons["펜"].firstMatch.tap()
        XCTAssertTrue(fountain.waitForExistence(timeout: 5))
        shoot("p1 pen options")
        fountain.tap()
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.8)
        shoot("p2 thick fountain pen")
        point(300, 600).tap()
        XCTAssertTrue(fountain.waitForNonExistence(timeout: 5))
        point(60, 300).press(forDuration: 0.05, thenDragTo: point(300, 330))
        app.buttons["펜"].firstMatch.tap()
        XCTAssertTrue(app.buttons["형광펜"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["형광펜"].firstMatch.tap()
        XCTAssertTrue(app.sliders.firstMatch.waitForExistence(timeout: 5))
        shoot("p3 highlighter options")
        point(300, 600).tap()
        XCTAssertTrue(app.sliders.firstMatch.waitForNonExistence(timeout: 5))
        app.buttons["초록"].tap()
        point(60, 360).press(forDuration: 0.05, thenDragTo: point(300, 390))
        shoot("p3 highlighter ink")
        // The pen button remembers the highlighter.
        app.buttons["지우개"].tap()
        app.buttons["펜"].firstMatch.tap()
        XCTAssertTrue(app.buttons["초록"].isSelected)
        XCTAssertTrue(app.buttons["하늘"].exists)

        app.buttons["텍스트"].tap()
        let keyboard = app.keyboards.firstMatch
        point(60, 100).tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        for key in ["h", "i"] { keyboard.keys[key].firstMatch.tap() }
        shoot("p4 typed")
        point(200, 200).tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        point(66, 100).doubleTap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        keyboard.keys["o"].firstMatch.tap()
        point(200, 200).tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        // Nothing typed, nothing left behind.
        point(60, 200).tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        point(200, 100).tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))

        // Typed and erased again, nothing left either: a tap starts a new text instead of opening the menu.
        for _ in 1...2 {
            // High enough that the page does not scroll for the keyboard.
            point(66, 190).tap()
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            keyboard.keys["o"].firstMatch.tap()
            keyboard.keys["delete"].firstMatch.tap()
            point(200, 60).tap()
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        }

        // The menu, and with it deleting, also works with the text tool.
        point(66, 100).tap()
        let delete = app.descendants(matching: .any)["삭제"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["필기로 되돌리기"].exists)
        shoot("p5 menu of a typed text")
        delete.tap()
        shoot("p6 deleted")
    }

    func testConvertsThroughAnotherApp() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(Note()), as: UTF8.self)
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let page = app.descendants(matching: .any)["page"].firstMatch
        func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            self.paperCorner(of: page).withOffset(CGVector(dx: x, dy: y))
        }
        func shoot(_ name: String) {
            sleep(1)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        app.buttons["설정"].firstMatch.tap()
        let toggle = app.switches["내 Claude·Gemini 앱으로 변환"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        if toggle.value as? String == "0" { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap() }
        shoot("h1 settings")
        XCTAssertEqual(toggle.value as? String, "1")
        app.buttons["완료"].tap()
        app.buttons["note"].firstMatch.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 10))

        // Tapping the chosen pen would open its options.
        let pen = app.buttons["펜"].firstMatch
        if !pen.isSelected { pen.tap() }
        point(100, 200).press(forDuration: 0.05, thenDragTo: point(300, 220))
        app.buttons["올가미"].tap()
        // Tapping it again shows the shapes.
        app.buttons["올가미"].tap()
        XCTAssertTrue(app.buttons["사각형"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["사각형"].firstMatch.tap()
        shoot("l0 shapes")
        point(700, 500).tap()
        XCTAssertTrue(app.buttons["사각형"].firstMatch.waitForNonExistence(timeout: 5))
        let convert = app.descendants(matching: .any)["변환"].firstMatch
        point(60, 150).press(forDuration: 0.05, thenDragTo: point(400, 280))
        XCTAssertTrue(convert.waitForExistence(timeout: 5))
        shoot("l1 picked")
        // The picked handwriting is dragged, then this is undone.
        point(200, 210).press(forDuration: 0.05, thenDragTo: point(500, 410))
        XCTAssertTrue(convert.waitForExistence(timeout: 5))
        shoot("l2 moved")
        app.descendants(matching: .any)["복제"].firstMatch.tap()
        shoot("l3 duplicated")
        app.buttons["실행 취소"].tap()
        app.buttons["실행 취소"].tap()
        shoot("l4 both undone")
        point(60, 350).press(forDuration: 0.05, thenDragTo: point(700, 550))
        // Without handwriting the area can still be captured.
        let copy = app.descendants(matching: .any)["캡처 복사"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        XCTAssertFalse(convert.exists)
        UIPasteboard.general.string = ""
        copy.tap()
        sleep(1)
        XCTAssertTrue(UIPasteboard.general.hasImages)
        point(60, 150).press(forDuration: 0.05, thenDragTo: point(400, 280))
        XCTAssertTrue(convert.waitForExistence(timeout: 5))
        app.descendants(matching: .any)["캡처"].firstMatch.tap()
        let share = app.descendants(matching: .any)["캡처 공유"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        share.tap()
        sleep(2)
        shoot("l5 share")
        point(1000, 600).tap()
        sleep(1)
        point(60, 150).press(forDuration: 0.05, thenDragTo: point(400, 280))
        XCTAssertTrue(convert.waitForExistence(timeout: 5))
        convert.tap()
        let formula = app.descendants(matching: .any)["화학식"].firstMatch
        XCTAssertTrue(formula.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["문장·단어"].firstMatch.exists)
        shoot("l6 kinds of conversion")
        formula.tap()
        XCTAssertTrue(app.buttons["이미지 복사하고 Claude 열기"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["이미지 복사하고 Gemini 열기"].exists)
        UIPasteboard.general.string = "```\nH₂O 물\n```"
        shoot("h2 hand over")
        let paste = app.buttons.matching(NSPredicate(format: "label IN %@", ["Paste", "붙여넣기"])).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        XCTAssertTrue(app.buttons["텍스트로 교체"].waitForExistence(timeout: 5))
        shoot("h3 answer")
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "value == %@", "H₂O 물")).firstMatch.exists)

        // A structure is compared and corrected before it is put on the page.
        point(1000, 100).tap()
        sleep(1)
        point(60, 150).press(forDuration: 0.05, thenDragTo: point(400, 280))
        XCTAssertTrue(convert.waitForExistence(timeout: 5))
        convert.tap()
        let kind = app.descendants(matching: .any)["구조식"].firstMatch
        XCTAssertTrue(kind.waitForExistence(timeout: 5))
        kind.tap()
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        UIPasteboard.general.string = "```\nCN(C)(C)Cc1ccccc1\n```"
        paste.tap()
        XCTAssertTrue(app.staticTexts["구조식 확인"].waitForExistence(timeout: 10))
        let warning = app.staticTexts["N 원자의 결합이 4개로 너무 많습니다."].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        shoot("s1 too many bonds")
        func atom(_ name: String) -> XCUICoordinate {
            app.buttons[name].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        }
        // Touching an atom opens what can be done with it.
        func choose(_ choice: String, for name: String) {
            atom(name).tap()
            XCTAssertTrue(app.buttons[choice].firstMatch.waitForExistence(timeout: 5), choice)
            shoot("s2 menu \(choice)")
            app.buttons[choice].firstMatch.tap()
            XCTAssertTrue(app.buttons[choice].firstMatch.waitForNonExistence(timeout: 5), choice)
        }
        // The tool bar behind this screen has an eraser too.
        func tapEraser() {
            app.buttons.matching(NSPredicate(format: "label == '지우개'")).allElementsBoundByIndex.first { $0.isHittable }?.tap()
        }
        app.buttons["그리기"].firstMatch.tap()
        choose("전하 +1", for: "원자 2, N")
        XCTAssertTrue(warning.waitForNonExistence(timeout: 5))
        shoot("s2 charged")
        // A line drawn from an atom adds one, a group replaces it, and a touched bond changes.
        atom("원자 9, C").press(forDuration: 0.05, thenDragTo: atom("원자 9, C").withOffset(CGVector(dx: -60, dy: 0)))
        XCTAssertTrue(app.buttons["원자 12, C"].firstMatch.waitForExistence(timeout: 5))
        shoot("s3 line drawn")
        choose("NO₂", for: "원자 12, C")
        XCTAssertTrue(app.buttons["원자 14, O"].firstMatch.waitForExistence(timeout: 5))
        shoot("s3 group")
        tapEraser()
        atom("원자 14, O").tap()
        XCTAssertTrue(app.buttons["원자 14, O"].firstMatch.waitForNonExistence(timeout: 5))
        app.buttons["되돌리기"].firstMatch.tap()
        XCTAssertTrue(app.buttons["원자 14, O"].firstMatch.waitForExistence(timeout: 5))
        tapEraser()
        let single = app.buttons["결합 1, 1중"].firstMatch
        XCTAssertTrue(single.exists)
        atom("결합 1, 1중").tap()
        XCTAssertTrue(app.buttons["결합 1, 2중"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["되돌리기"].firstMatch.tap()
        XCTAssertTrue(single.waitForExistence(timeout: 5))
        choose("5각형", for: "고리 1, 6각형")
        XCTAssertTrue(app.buttons["고리 1, 5각형"].firstMatch.waitForExistence(timeout: 5))
        shoot("s3 smaller ring")
        app.buttons["되돌리기"].firstMatch.tap()
        XCTAssertTrue(app.buttons["고리 1, 6각형"].firstMatch.waitForExistence(timeout: 5))
        // Wiped over with the eraser, all of it goes at once.
        tapEraser()
        let oxygen = atom("원자 14, O")
        oxygen.withOffset(CGVector(dx: -30, dy: 0)).press(forDuration: 0.05, thenDragTo: oxygen.withOffset(CGVector(dx: 30, dy: 0)))
        XCTAssertTrue(app.buttons["원자 14, O"].firstMatch.waitForNonExistence(timeout: 5))
        shoot("s5 wiped")
        app.buttons["되돌리기"].firstMatch.tap()
        XCTAssertTrue(app.buttons["원자 14, O"].firstMatch.waitForExistence(timeout: 5))
        // The other way: chosen below, then touched.
        app.buttons["터치"].firstMatch.tap()
        app.buttons["Br"].firstMatch.tap()
        shoot("s6 tools")
        atom("원자 9, C").tap()
        XCTAssertTrue(app.buttons["원자 15, Br"].firstMatch.waitForExistence(timeout: 5))
        shoot("s6 added")
        app.buttons["되돌리기"].firstMatch.tap()
        XCTAssertTrue(app.buttons["원자 14, O"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["그리기"].firstMatch.tap()
        let bond = app.buttons["원자 2, N"].firstMatch, end = app.buttons["원자 1, C"].firstMatch
        let before = CGVector(dx: end.frame.midX - bond.frame.midX, dy: end.frame.midY - bond.frame.midY)
        // The handle goes around the middle of the atoms.
        let atoms = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '원자'")).allElementsBoundByIndex
        let places = atoms.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }
        let (xs, ys) = (places.map(\.x), places.map(\.y))
        let middle = CGPoint(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2)
        let handle = app.descendants(matching: .any)["회전 손잡이"].firstMatch
        let (x, y) = (handle.frame.midX - middle.x, handle.frame.midY - middle.y), angle = CGFloat(37) * .pi / 180
        let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(
            dx: x * cos(angle) - y * sin(angle) - x, dy: x * sin(angle) + y * cos(angle) - y)))
        shoot("s7 turned")
        let after = CGVector(dx: end.frame.midX - bond.frame.midX, dy: end.frame.midY - bond.frame.midY)
        // The size can change, the direction is about 37 degrees further.
        XCTAssertEqual(cos(atan2(after.dy, after.dx) - atan2(before.dy, before.dx) - angle), 1, accuracy: 0.005)
        app.buttons["모양 정리"].firstMatch.tap()
        shoot("s3 cleaned")
        app.buttons["노트에 넣기"].tap()
        XCTAssertTrue(app.staticTexts["구조식 확인"].waitForNonExistence(timeout: 5))
        shoot("s4 on the page")
    }

    func testShapesTapesAndSearch() throws {
        continueAfterFailure = false
        let note = Note(title: "Water", formulas: [
            Formula(text: "H₂O", area: CGRect(x: 100, y: 100, width: 200, height: 60), ink: PKDrawing())
        ])
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(note), as: UTF8.self)
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        app.buttons["note"].firstMatch.tap()
        let page = app.descendants(matching: .any)["page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            self.paperCorner(of: page).withOffset(CGVector(dx: x, dy: y))
        }
        func shoot(_ name: String) {
            sleep(1)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        let pen = app.buttons["펜"].firstMatch
        if !pen.isSelected { pen.tap() }
        // Held at the end the line becomes level, otherwise it stays as it was drawn.
        point(100, 300).press(forDuration: 0.05, thenDragTo: point(400, 315), withVelocity: .default, thenHoldForDuration: 1.5)
        point(100, 360).press(forDuration: 0.05, thenDragTo: point(400, 375))
        shoot("s1 held and not held")

        app.buttons["올가미"].tap()
        app.buttons["올가미"].tap()
        XCTAssertTrue(app.buttons["사각형"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["사각형"].firstMatch.tap()
        point(700, 500).tap()
        XCTAssertTrue(app.buttons["사각형"].firstMatch.waitForNonExistence(timeout: 5))
        let convert = app.descendants(matching: .any)["변환"].firstMatch
        point(60, 60).press(forDuration: 0.05, thenDragTo: point(460, 335))
        XCTAssertTrue(convert.waitForExistence(timeout: 5))
        shoot("s2 text and ink picked")
        point(413, 313).press(forDuration: 0.05, thenDragTo: point(613, 413))
        XCTAssertTrue(convert.waitForExistence(timeout: 5))
        shoot("s3 enlarged")
        app.buttons["실행 취소"].tap()
        shoot("s4 undone")

        app.buttons["가림 테이프"].tap()
        let (hide, show) = (app.buttons["모두 가리기"].firstMatch, app.buttons["모두 보기"].firstMatch)
        XCTAssertFalse(show.isEnabled)
        point(90, 90).press(forDuration: 0.05, thenDragTo: point(330, 180))
        shoot("s5 covered")
        XCTAssertTrue(show.isEnabled)
        point(150, 130).tap()
        shoot("s6 shown")
        XCTAssertTrue(hide.isEnabled)
        XCTAssertFalse(show.isEnabled)
        hide.tap()
        XCTAssertTrue(show.isEnabled)
        app.buttons["지우개"].tap()
        point(150, 130).tap()
        app.buttons["가림 테이프"].tap()
        XCTAssertFalse(show.isEnabled)
        XCTAssertFalse(hide.isEnabled)

        app.buttons["찾기"].firstMatch.tap()
        let field = app.textFields["노트에서 찾기"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("h2o")
        XCTAssertTrue(app.staticTexts["1/1"].waitForExistence(timeout: 60))
        shoot("s7 found")
        app.buttons["찾기 끝내기"].tap()

        app.buttons["노트 목록"].firstMatch.tap()
        let search = app.textFields["노트 검색"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("h2o")
        sleep(2)
        XCTAssertTrue(app.buttons["note"].firstMatch.waitForExistence(timeout: 60))
        shoot("s8 library search")
        search.typeText("zz")
        XCTAssertTrue(app.buttons["note"].firstMatch.waitForNonExistence(timeout: 5))
    }

    func testPaperAndPages() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(Note(title: "Old")), as: UTF8.self)
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        func shoot(_ name: String) {
            sleep(1)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        app.buttons["새 노트"].firstMatch.tap()
        app.buttons["줄 노트"].firstMatch.tap()
        let page = app.descendants(matching: .any)["page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            self.paperCorner(of: page).withOffset(CGVector(dx: x, dy: y))
        }
        let pen = app.buttons["펜"].firstMatch
        if !pen.isSelected { pen.tap() }
        point(100, 200).press(forDuration: 0.05, thenDragTo: point(400, 200))
        shoot("n1 lined")
        func menu(_ item: String, in name: String = "더 보기") {
            app.buttons[name].firstMatch.tap()
            XCTAssertTrue(app.buttons[item].firstMatch.waitForExistence(timeout: 5))
            app.buttons[item].firstMatch.tap()
        }
        menu("맨 끝에 빈 페이지 추가", in: "페이지 추가")
        shoot("n2 second page")
        point(100, 300).press(forDuration: 0.05, thenDragTo: point(400, 300))
        menu("용지와 배경색")
        XCTAssertTrue(app.buttons["모눈"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["모눈"].firstMatch.tap()
        shoot("n3 grid, ink on the second page")
        page.pinch(withScale: 2, velocity: 2)
        shoot("n4 zoomed")
        app.buttons["페이지 추가"].firstMatch.tap()
        let remove = app.buttons["빈 마지막 페이지 삭제"].firstMatch
        XCTAssertFalse(remove.isEnabled)
        app.buttons["맨 끝에 빈 페이지 추가"].firstMatch.tap()
        app.buttons["페이지 추가"].firstMatch.tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        XCTAssertTrue(remove.isEnabled)

        // The empty third page is moved to the front, so the last one is not empty any more.
        // The first tap only closes the menu.
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).tap()
        sleep(1)
        app.buttons["페이지 목차"].firstMatch.tap()
        let third = app.buttons["3페이지"].firstMatch
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        shoot("o1 pages")
        // A slow machine lifts the row only after more than a second.
        third.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 2, thenDragTo: app.buttons["1페이지"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)),
            withVelocity: .slow, thenHoldForDuration: 0.5)
        shoot("o2 arranged")
        app.buttons["2페이지"].firstMatch.tap()
        shoot("o3 opened the second page")
        app.buttons["페이지 추가"].firstMatch.tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        XCTAssertFalse(remove.isEnabled)
        // The first tap only closes the menu.
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).tap()
        sleep(1)
        app.buttons["페이지 목차"].firstMatch.tap()
        app.buttons["완료"].firstMatch.tap()

        app.buttons["노트 목록"].firstMatch.tap()
        app.buttons["새 폴더"].firstMatch.tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.typeText("Chem")
        app.alerts.buttons["저장"].tap()
        let folder = app.buttons["folder"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        shoot("q1 library")
        let notes = app.buttons.matching(identifier: "note")
        XCTAssertEqual(notes.count, 2)
        notes.firstMatch.press(forDuration: 1.2)
        app.buttons["폴더로 이동"].firstMatch.tap()
        app.buttons["Chem"].firstMatch.tap()
        sleep(1)
        XCTAssertEqual(notes.count, 1)
        folder.tap()
        XCTAssertTrue(app.buttons["모든 노트"].firstMatch.waitForExistence(timeout: 5))
        shoot("q2 folder")
        XCTAssertEqual(notes.count, 1)
    }

    /// Runs late, because how pages are turned is remembered.
    func testTurnsAndAddsPages() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let note = Note(title: "Turns", pageCount: 1, paper: .lined)
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(note), as: UTF8.self)
        app.launchArguments = ["-fingerDraws", "<false/>"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        func shoot(_ name: String) {
            sleep(1)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        app.buttons["note"].firstMatch.tap()
        let page = app.descendants(matching: .any)["page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        let pen = app.buttons["펜"].firstMatch
        if !pen.isSelected { pen.tap() }
        let middle = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        func drag(_ x: CGFloat, _ y: CGFloat) {
            middle.withOffset(CGVector(dx: -x / 2, dy: -y / 2)).press(
                forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: x / 2, dy: y / 2)), withVelocity: .default, thenHoldForDuration: 0.3)
        }
        func menu(_ item: String, in name: String = "더 보기") {
            app.buttons[name].firstMatch.tap()
            XCTAssertTrue(app.buttons[item].firstMatch.waitForExistence(timeout: 5), item)
            app.buttons[item].firstMatch.tap()
        }
        func expect(_ number: String) {
            XCTAssertTrue(app.buttons[number].firstMatch.waitForExistence(timeout: 5), number)
        }

        // Pulled up at the end, the note gets a second page.
        for _ in 1...4 { drag(0, -400) }
        sleep(1)
        shoot("y1 pulled up")
        // Pulled down at the start, it gets one before the first.
        let listed = app.buttons.matching(NSPredicate(format: "label MATCHES '[0-9]+페이지'"))
        app.buttons["페이지 목차"].firstMatch.tap()
        XCTAssertTrue(listed.firstMatch.waitForExistence(timeout: 5))
        let before = listed.count
        listed.firstMatch.tap()
        sleep(1)
        drag(0, 400)
        sleep(1)
        app.buttons["페이지 목차"].firstMatch.tap()
        XCTAssertTrue(listed.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(listed.count, before + 1)
        app.buttons["완료"].firstMatch.tap()
        menu("좌우로 넘기기")
        shoot("y2 one page at a time")
        let added = app.buttons.matching(NSPredicate(format: "label MATCHES '[0-9]+ / [0-9]+'")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 5))
        var count = try XCTUnwrap(Int(added.label.split(separator: " ").last ?? ""))
        XCTAssertGreaterThan(count, 1)

        app.buttons[added.label].firstMatch.tap()
        app.buttons["1페이지"].firstMatch.tap()
        expect("1 / \(count)")
        drag(-400, 0)
        expect("2 / \(count)")
        shoot("y3 second page")
        drag(400, 0)
        expect("1 / \(count)")
        // Neither does a quick swipe add a page, however long.
        middle.withOffset(CGVector(dx: -300, dy: 0)).press(
            forDuration: 0.02, thenDragTo: middle.withOffset(CGVector(dx: 300, dy: 0)), withVelocity: 3000, thenHoldForDuration: 0)
        sleep(1)
        expect("1 / \(count)")
        // A short drag does not turn, a long one adds a page before the first.
        drag(-60, 0)
        drag(60, 0)
        expect("1 / \(count)")
        drag(500, 0)
        count += 1
        expect("1 / \(count)")
        menu("이 페이지 뒤에 빈 페이지 추가", in: "페이지 추가")
        expect("2 / \(count + 1)")
        shoot("y4 added in between")
        for number in 3...(count + 1) {
            drag(-400, 0)
            expect("\(number) / \(count + 1)")
        }
        drag(-500, 0)
        expect("\(count + 2) / \(count + 2)")
        shoot("y5 pulled to the side")

        // The same while reading.
        app.buttons["읽기"].firstMatch.tap()
        sleep(2)
        expect("\(count + 2) / \(count + 2)")
        shoot("y6 reader")
        // The system turns the page after half of the width, or after a flick.
        drag(900, 0)
        expect("\(count + 1) / \(count + 2)")
        drag(-900, 0)
        expect("\(count + 2) / \(count + 2)")
        sleep(1)
        drag(-500, 0)
        expect("\(count + 3) / \(count + 3)")
        shoot("y7 added while reading")
        // The new page is in the middle and not where the finger had pulled the last one.
        let middles = app.descendants(matching: .any)["reader"].firstMatch.textViews.allElementsBoundByIndex.map(\.frame.midX)
        XCTAssertTrue(middles.contains { abs($0 - app.frame.midX) < 5 }, "\(middles)")
        menu("위아래로 스크롤")
        sleep(1)
        shoot("y8 scrolled again")
        expect("\(count + 3) / \(count + 3)")
        app.buttons["펜"].firstMatch.tap()
    }

    func testAddsAndDeletesPagesOfAPDF() throws {
        continueAfterFailure = false
        let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 700, height: 500)).pdfData { context in
            for page in 1...3 {
                context.beginPage()
                ("Page \(page)" as NSString).draw(at: CGPoint(x: 110, y: 110), withAttributes: [.font: UIFont.systemFont(ofSize: 60)])
            }
        }
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_PDF"] = pdf.base64EncodedString()
        app.launchArguments = ["-flipsPages", "<false/>"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        func shoot(_ name: String) {
            sleep(1)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        func expect(_ number: String) {
            XCTAssertTrue(app.buttons[number].firstMatch.waitForExistence(timeout: 5), number)
        }
        let middle = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        func drag(_ y: CGFloat) {
            middle.withOffset(CGVector(dx: 0, dy: -y / 2)).press(
                forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: y / 2)), withVelocity: .default, thenHoldForDuration: 0.3)
        }
        app.buttons["note"].firstMatch.tap()
        expect("1 / 3")
        drag(450)
        expect("1 / 4")
        shoot("w1 page before the PDF")
        app.buttons["페이지 추가"].firstMatch.tap()
        app.buttons["이 페이지 뒤에 빈 페이지 추가"].firstMatch.tap()
        expect("2 / 5")
        app.buttons["더 보기"].firstMatch.tap()
        let paper = app.buttons["이 페이지의 용지와 배경색"].firstMatch
        XCTAssertTrue(paper.waitForExistence(timeout: 5))
        paper.tap()
        XCTAssertTrue(app.buttons["검은색"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["검은색"].firstMatch.tap()
        app.buttons["모눈"].firstMatch.tap()
        XCTAssertTrue(app.buttons["검은색"].firstMatch.waitForNonExistence(timeout: 5))
        expect("2 / 5")
        shoot("w6 black page in the PDF")
        app.buttons["펜"].firstMatch.tap()
        XCTAssertTrue(app.buttons["하양"].firstMatch.waitForExistence(timeout: 5))
        shoot("w7 writing on it")
        app.buttons["읽기"].firstMatch.tap()
        expect("2 / 5")

        app.buttons["페이지 목차"].firstMatch.tap()
        let first = app.buttons["1페이지"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        // The empty page goes at once.
        first.swipeLeft()
        shoot("w2 swiped")
        app.buttons["삭제"].firstMatch.tap()
        sleep(1)
        // The next one is empty too, the third has a page of the PDF.
        app.buttons["2페이지"].firstMatch.swipeLeft()
        app.buttons["삭제"].firstMatch.tap()
        let confirm = app.alerts.buttons["지우기"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        shoot("w3 asks first")
        confirm.tap()
        XCTAssertTrue(app.buttons["4페이지"].firstMatch.waitForNonExistence(timeout: 5))
        shoot("w4 three pages left")
        app.buttons["완료"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH ' / 3'")).firstMatch.waitForExistence(timeout: 5))
        shoot("w5 reader without the page")
    }

    func testPicksAFont() throws {
        let note = Note(formulas: [
            Formula(text: "H₂O", area: CGRect(x: 400, y: 200, width: 200, height: 60), ink: PKDrawing())
        ])
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(note), as: UTF8.self)
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        app.buttons["note"].firstMatch.tap()
        let page = app.descendants(matching: .any)["page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        self.paperCorner(of: page).withOffset(CGVector(dx: 430, dy: 230)).tap()
        let font = app.descendants(matching: .any)["글꼴"].firstMatch
        XCTAssertTrue(font.waitForExistence(timeout: 5))
        font.tap()
        sleep(3)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "fonts"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testSelectsTheTextOfAScanWithAFinger() throws {
        continueAfterFailure = false
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        let scan = UIGraphicsImageRenderer(size: CGSize(width: 700, height: 500), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 700, height: 500))
            ("Benzene ring" as NSString).draw(at: CGPoint(x: 100, y: 100), withAttributes: [.font: UIFont.systemFont(ofSize: 40)])
        }
        let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 700, height: 500)).pdfData {
            $0.beginPage()
            scan.draw(at: .zero)
        }
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_PDF"] = pdf.base64EncodedString()
        // Only the Pencil draws, a finger scrolls.
        app.launchArguments = ["-fingerDraws", "<false/>"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        app.buttons["설정"].firstMatch.tap()
        let toggle = app.switches["손가락으로 필기"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        app.swipeUp()
        XCTAssertTrue(app.buttons["Google 계정으로 로그인"].waitForExistence(timeout: 5))
        let settings = XCTAttachment(screenshot: app.screenshot())
        settings.name = "b1 backup"
        settings.lifetime = .keepAlways
        add(settings)
        app.buttons["완료"].tap()
        app.buttons["note"].firstMatch.tap()
        let reader = app.descendants(matching: .any)["reader"].firstMatch
        XCTAssertTrue(reader.waitForExistence(timeout: 10))
        sleep(2)
        reader.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 160 * reader.frame.width / 700, dy: 128 * reader.frame.width / 700)).press(forDuration: 1.5)
        sleep(4)
        let live = XCTAttachment(screenshot: app.screenshot())
        live.name = "r0 reader on a scan"
        live.lifetime = .keepAlways
        add(live)
        app.buttons["스캔 글자 선택"].tap()
        let page = app.descendants(matching: .any)["page"].firstMatch
        // A menu that is still open can take the first tap.
        if !page.waitForExistence(timeout: 3) { app.buttons["스캔 글자 선택"].tap() }
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        let scale = page.frame.width / 700
        func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            self.paperCorner(of: page).withOffset(CGVector(dx: x * scale, dy: y * scale))
        }
        // Not waiting for the page to be read, the menu comes when it is.
        point(105, 125).press(forDuration: 0.05, thenDragTo: point(230, 128))
        let copy = app.descendants(matching: .any)["복사"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 60))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "r1 text of a scan"
        shot.lifetime = .keepAlways
        add(shot)
        UIPasteboard.general.image = UIImage(systemName: "circle")
        copy.tap()
        sleep(1)
        XCTAssertTrue(UIPasteboard.general.hasStrings)
    }

    func testPlacesShapesByTouch() throws {
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(Note(title: "Shapes")), as: UTF8.self)
        // A finger places shapes also when only the Pencil writes.
        app.launchArguments = ["-fingerDraws", "<false/>"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        app.buttons["note"].firstMatch.tap()
        let page = app.descendants(matching: .any)["page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        func shoot(_ name: String) {
            sleep(1)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        let corner = self.paperCorner(of: page)
        func place(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { corner.withOffset(CGVector(dx: x, dy: y)) }
        let tool = app.buttons["도형"].firstMatch
        if !tool.isSelected { tool.tap() }
        for (index, name) in ["정육각형", "벤젠", "화살표", "사각형"].enumerated() {
            tool.tap()
            let kind = app.buttons[name].firstMatch
            XCTAssertTrue(kind.waitForExistence(timeout: 5))
            if index == 0 { shoot("p1 kinds") }
            kind.tap()
            sleep(1)
            place(150 + CGFloat(index) * 200, 200).tap()
            sleep(1)
        }
        // The last one is picked: make it larger, then move it.
        place(822, 272).press(forDuration: 0.1, thenDragTo: place(900, 350))
        shoot("p2 placed and enlarged")
        place(800, 230).press(forDuration: 0.1, thenDragTo: place(400, 450))
        shoot("p3 moved")
        // The handle at the bottom left turns it, here by about 45 degrees.
        place(298, 540).press(forDuration: 0.1, thenDragTo: place(258, 441))
        shoot("p3 turned")
        place(400, 450).tap()
        XCTAssertTrue(app.descendants(matching: .any)["캡처"].firstMatch.waitForExistence(timeout: 5))
        shoot("p4 menu")
        // While writing with the Pencil a finger picks a shape by touching it.
        place(1000, 550).tap()
        app.buttons["펜"].firstMatch.tap()
        sleep(1)
        place(150, 200).tap()
        shoot("p5 picked with the pen")
        place(222, 272).press(forDuration: 0.1, thenDragTo: place(290, 340))
        shoot("p6 enlarged with the pen")
        place(1000, 550).tap()
        shoot("p7 let go")
    }

    /// HO–CH₂–CH₃
    private var ethanol: Structure {
        Structure(
            atoms: [
                .init(x: 0, y: 0, label: "O", charge: 0, hydrogens: 1, bonds: 1, hasTooManyBonds: false),
                .init(x: 1, y: 0.5, label: "C", charge: 0, hydrogens: 2, bonds: 2, hasTooManyBonds: false),
                .init(x: 2, y: 0, label: "C", charge: 0, hydrogens: 3, bonds: 1, hasTooManyBonds: false)
            ],
            bonds: [.init(from: 0, to: 1, order: 1, side: 0, wedge: 0), .init(from: 1, to: 2, order: 1, side: 0, wedge: 0)],
            smiles: "CCO", molfile: """



              3  2  0  0  0  0  0  0  0  0999 V2000
                0.0000    0.0000    0.0000 O   0  0
                1.0000   -0.5000    0.0000 C   0  0
                2.0000    0.0000    0.0000 C   0  0
              1  2  1  0
              2  3  1  0
            M  END
            """)
    }

    func testDrawsStructuresAndErasesWide() throws {
        continueAfterFailure = false
        let formula = Formula(text: "CCO", ink: PKDrawing(), origin: CGPoint(x: 300, y: 100), fontSize: 24, structure: ethanol)
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(Note(title: "Draws", formulas: [formula])), as: UTF8.self)
        app.launchArguments = ["-fingerDraws", "<true/>"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        app.buttons["note"].firstMatch.tap()
        let page = app.descendants(matching: .any)["page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        func place(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            self.paperCorner(of: page).withOffset(CGVector(dx: x, dy: y))
        }
        func shoot(_ name: String) {
            sleep(1)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        func atom(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
        func center(_ element: XCUIElement) -> XCUICoordinate { element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)) }
        /// From the first atom to the second one, in degrees.
        func direction(_ first: String, _ second: String) -> CGFloat {
            let (a, b) = (atom(first).frame, atom(second).frame)
            return atan2(b.midY - a.midY, b.midX - a.midX) * 180 / .pi
        }

        // Turned on the page with the handle at the bottom left, by an angle of the user's choice.
        // Another touch of the chosen pen would open its options.
        let pen = app.buttons["펜"].firstMatch
        if !pen.isSelected { pen.tap() }
        let frame = try XCTUnwrap(formula.layout?.frame)
        place(frame.midX, frame.midY).tap()
        XCTAssertTrue(app.descendants(matching: .any)["편집"].firstMatch.waitForExistence(timeout: 5))
        shoot("t1 handle")
        let handle = CGPoint(x: frame.minX - 8, y: frame.maxY + 8)
        let (x, y) = (handle.x - frame.midX, handle.y - frame.midY), angle = CGFloat(50) * .pi / 180
        place(handle.x, handle.y).press(forDuration: 0.1, thenDragTo: place(
            frame.midX + x * cos(angle) - y * sin(angle), frame.midY + x * sin(angle) + y * cos(angle)))
        shoot("t2 turned")
        let draw = app.buttons["구조식 그리기"].firstMatch
        draw.tap()
        // With this tool a touch opens it at once.
        place(frame.midX, frame.midY).tap()
        XCTAssertTrue(app.navigationBars["구조식 편집"].waitForExistence(timeout: 5))
        shoot("t3 opened")
        // It was at 26.6 degrees.
        XCTAssertEqual(direction("원자 1, O", "원자 2, C"), 76.6, accuracy: 4)
        app.buttons["취소"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["구조식 편집"].waitForNonExistence(timeout: 5))

        // A touch beside it starts a new one on an empty sheet.
        place(800, 200).tap()
        let sheet = app.navigationBars["구조식 그리기"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        shoot("t4 empty")
        let done = app.buttons["완료"].firstMatch
        XCTAssertFalse(done.isEnabled)
        app.buttons["그리기"].firstMatch.tap()
        let middle = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 100, dy: 60)))
        XCTAssertTrue(atom("원자 2, C").waitForExistence(timeout: 5))
        center(atom("원자 2, C")).press(forDuration: 0.05, thenDragTo: center(atom("원자 2, C")).withOffset(CGVector(dx: 80, dy: -46)))
        XCTAssertTrue(atom("원자 3, C").waitForExistence(timeout: 5))
        shoot("t5 drawn")
        for _ in 1...2 { app.buttons["되돌리기"].firstMatch.tap() }
        XCTAssertTrue(atom("원자 1, C").waitForNonExistence(timeout: 5))
        app.buttons["벤젠"].firstMatch.tap()
        XCTAssertTrue(atom("고리 1, 6각형").waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        shoot("t6 benzene on the page")
        // The first line can also be drawn on the page.
        place(300, 400).press(forDuration: 0.05, thenDragTo: place(420, 460))
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(atom("원자 2, C").waitForExistence(timeout: 5))
        shoot("t7 begun on the page")
        done.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        shoot("t8 on the page")

        // The thick eraser takes a line that it passes at some distance, the thin one does not. Then the same for a part of the line.
        app.buttons["펜"].firstMatch.tap()
        place(600, 450).press(forDuration: 0.05, thenDragTo: place(900, 450))
        shoot("t9 line")
        app.buttons["지우개"].firstMatch.tap()
        for (kind, name) in [("획 단위", "whole"), ("문지른 만큼", "part")] {
            app.buttons[kind].firstMatch.tap()
            for width in ["가늘게", "굵게"] {
                let button = app.buttons[width].firstMatch
                if !button.isSelected { button.tap() }
                place(700, 470).press(forDuration: 0.05, thenDragTo: place(800, 470))
                shoot("u1 \(name) \(width)")
            }
            app.buttons["실행 취소"].firstMatch.tap()
            shoot("u2 \(name) undone")
        }
        app.buttons["획 단위"].firstMatch.tap()
        place(750, 450).tap()
        shoot("u3 tapped")
        app.buttons["지우개"].firstMatch.tap()
        XCTAssertTrue(app.sliders.firstMatch.waitForExistence(timeout: 5))
        shoot("u4 options")
        place(500, 550).tap()
        XCTAssertTrue(app.sliders.firstMatch.waitForNonExistence(timeout: 5))
        app.buttons["보통"].firstMatch.tap()
        app.buttons["펜"].firstMatch.tap()
    }

    func testCopiesAndPastesByTouch() throws {
        continueAfterFailure = false
        let note = Note(title: "Copies", formulas: [
            Formula(text: "H₂O", ink: PKDrawing(), origin: CGPoint(x: 100, y: 80), fontSize: 30),
            Formula(text: "CCO", ink: PKDrawing(), origin: CGPoint(x: 300, y: 80), fontSize: 20, structure: ethanol)
        ])
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(note), as: UTF8.self)
        app.launchArguments = ["-fingerDraws", "<false/>"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        app.buttons["note"].firstMatch.tap()
        let page = app.descendants(matching: .any)["page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        func place(_ point: CGPoint) -> XCUICoordinate {
            self.paperCorner(of: page).withOffset(CGVector(dx: point.x, dy: point.y))
        }
        func shoot(_ name: String) {
            sleep(1)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        func item(_ name: String) -> XCUIElement { app.descendants(matching: .any)[name].firstMatch }
        func copy(_ point: CGPoint, _ name: String) {
            place(point).tap()
            XCTAssertTrue(item("복사").waitForExistence(timeout: 5), name)
            shoot("\(name) copy")
            UIPasteboard.general.items = []
            item("복사").tap()
            sleep(1)
            XCTAssertEqual(UIPasteboard.general.numberOfItems, 1, name)
        }
        func paste(_ point: CGPoint, _ name: String) {
            place(point).press(forDuration: 1)
            XCTAssertTrue(item("붙여넣기").waitForExistence(timeout: 5), name)
            shoot("\(name) menu")
            item("붙여넣기").tap()
            shoot("\(name) pasted")
        }

        // The Pencil's tools, where a finger only touches.
        if !app.buttons["펜"].firstMatch.isSelected { app.buttons["펜"].firstMatch.tap() }
        let frames = note.formulas.compactMap { $0.layout?.frame }
        copy(CGPoint(x: frames[0].midX, y: frames[0].midY), "c1 text")
        paste(CGPoint(x: 150, y: 300), "c1 text")
        copy(CGPoint(x: frames[1].midX, y: frames[1].midY), "c2 structure")
        paste(CGPoint(x: 400, y: 300), "c2 structure")
        // Changed where it is on the page, and still changed when it is opened again.
        let structurePlace = CGPoint(x: frames[1].midX, y: frames[1].midY)
        func openStructure() {
            place(structurePlace).tap()
            XCTAssertTrue(item("편집").waitForExistence(timeout: 5))
            shoot("e1 menu")
            item("편집").tap()
            XCTAssertTrue(app.staticTexts["구조식 편집"].waitForExistence(timeout: 5))
        }
        openStructure()
        app.buttons["그리기"].firstMatch.tap()
        func atom(_ name: String) -> XCUICoordinate {
            app.buttons[name].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        }
        // The only letter that is one straight line. When it is not read, the menu of the atom opens instead.
        atom("원자 1, O").withOffset(CGVector(dx: 0, dy: -28))
            .press(forDuration: 0.05, thenDragTo: atom("원자 1, O").withOffset(CGVector(dx: 0, dy: 28)))
        sleep(2)
        shoot("e2 written")
        if app.staticTexts["이 원자를 바꾸기"].exists {
            atom("원자 2, C").withOffset(CGVector(dx: 0, dy: 200)).tap()
        } else {
            XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '원자' AND label ENDSWITH ', I'")).count, 1)
            app.buttons["되돌리기"].firstMatch.tap()
        }
        XCTAssertTrue(app.buttons["원자 1, O"].firstMatch.waitForExistence(timeout: 5))
        atom("원자 3, C").tap()
        XCTAssertTrue(app.buttons["NH₂"].firstMatch.waitForExistence(timeout: 5))
        shoot("e2 menu")
        app.buttons["NH₂"].firstMatch.tap()
        XCTAssertTrue(app.buttons["원자 3, N"].firstMatch.waitForExistence(timeout: 5))
        shoot("e2 changed")
        app.buttons["완료"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["구조식 편집"].waitForNonExistence(timeout: 5))
        shoot("e3 on the page")
        openStructure()
        XCTAssertTrue(app.buttons["원자 3, N"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["취소"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["구조식 편집"].waitForNonExistence(timeout: 5))
        app.buttons["도형"].firstMatch.tap()
        place(CGPoint(x: 700, y: 120)).tap()
        sleep(1)
        place(CGPoint(x: 1000, y: 550)).tap()
        sleep(1)
        // On the left side of the hexagon.
        copy(CGPoint(x: 700 - 52, y: 120), "c3 shape")
        paste(CGPoint(x: 700, y: 400), "c3 shape")
        app.buttons["텍스트"].firstMatch.tap()
        UIPasteboard.general.string = "from another app"
        paste(CGPoint(x: 150, y: 500), "c4 string")
        XCTAssertTrue(app.buttons["글꼴과 크기"].waitForExistence(timeout: 5))
        shoot("c5 all")
    }

    func testStraightensOnShortAndLongPDFs() throws {
        for count in [1, 150] {
            let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { context in
                for page in 1...count {
                    context.beginPage()
                    ("Page \(page)" as NSString).draw(at: CGPoint(x: 60, y: 30), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
                }
            }
            let app = XCUIApplication()
            app.launchEnvironment["NOTE_PDF"] = pdf.base64EncodedString()
            app.launchArguments = ["-fingerDraws", "<true/>"]
            XCUIDevice.shared.orientation = .landscapeLeft
            app.launch()
            func shoot(_ name: String) {
                sleep(1)
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "w\(count) \(name)"
                shot.lifetime = .keepAlways
                add(shot)
            }
            app.buttons["note"].firstMatch.tap()
            let counter = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", " / \(count)")).firstMatch
            XCTAssertTrue(counter.waitForExistence(timeout: 10))
            let page = app.descendants(matching: .any)["page"].firstMatch
            func draw(_ y: CGFloat, holds: Bool) {
                let corner = self.paperCorner(of: page)
                let (from, to) = (corner.withOffset(CGVector(dx: 100, dy: y)), corner.withOffset(CGVector(dx: 400, dy: y + 15)))
                if holds {
                    from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 1.5)
                } else {
                    from.press(forDuration: 0.05, thenDragTo: to)
                }
            }
            for place in count == 1 ? ["top"] : ["top", "deep"] {
                if place == "deep" {
                    app.buttons["읽기"].tap()
                    counter.tap()
                    sleep(1)
                    for _ in 0..<4 { app.collectionViews.firstMatch.swipeUp(velocity: .fast) }
                    sleep(1)
                    app.collectionViews.firstMatch.cells.element(boundBy: 2).tap()
                    sleep(1)
                }
                app.buttons["펜"].firstMatch.tap()
                XCTAssertTrue(page.waitForExistence(timeout: 5))
                draw(150, holds: false)
                shoot("\(place) 1 not held")
                draw(220, holds: true)
                shoot("\(place) 2 held")
                draw(290, holds: true)
                shoot("\(place) 3 held again")
                app.buttons["읽기"].tap()
                sleep(1)
                shoot("\(place) 4 reading")
            }
            app.terminate()
        }
    }

    func testStraightenedStrokesLookLikeTheDrawnOnes() throws {
        let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { context in
            context.beginPage()
            UIColor(white: 0.85, alpha: 1).setFill()
            context.fill(CGRect(x: 120, y: 0, width: 60, height: 842))
        }
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_PDF"] = pdf.base64EncodedString()
        app.launchArguments = ["-fingerDraws", "<true/>"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        app.buttons["note"].firstMatch.tap()
        let pen = app.buttons["펜"].firstMatch
        XCTAssertTrue(pen.waitForExistence(timeout: 10))
        pen.tap()
        let page = app.descendants(matching: .any)["page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        let corner = self.paperCorner(of: page)
        for (index, name) in ["볼펜", "만년필", "연필", "펜"].enumerated() {
            pen.tap()
            let kind = app.buttons.matching(NSPredicate(format: "label == %@", name))
            XCTAssertTrue(app.buttons["볼펜"].firstMatch.waitForExistence(timeout: 5))
            kind.element(boundBy: kind.count - 1).tap()
            corner.withOffset(CGVector(dx: 800, dy: 500)).tap()
            sleep(1)
            let y = 60 + CGFloat(index) * 120
            corner.withOffset(CGVector(dx: 60, dy: y))
                .press(forDuration: 0.05, thenDragTo: corner.withOffset(CGVector(dx: 460, dy: y + 15)))
            corner.withOffset(CGVector(dx: 60, dy: y + 50)).press(
                forDuration: 0.05, thenDragTo: corner.withOffset(CGVector(dx: 460, dy: y + 65)), withVelocity: .default,
                thenHoldForDuration: 1.5)
            sleep(1)
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "z1 pens"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["노트 목록"].firstMatch.tap()
        app.buttons["설정"].firstMatch.tap()
        XCTAssertTrue(app.switches["손가락으로 필기"].firstMatch.waitForExistence(timeout: 5))
        for _ in 0..<3 { app.collectionViews.firstMatch.swipeUp() }
        // One for each pen. Their ink was too thin to see when it had the width of the tool.
        let shown = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "화면에 보임"))
        XCTAssertEqual(shown.count, 4)
        let log = XCTAttachment(screenshot: app.screenshot())
        log.name = "z2 log"
        log.lifetime = .keepAlways
        add(log)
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
        app.buttons["note"].firstMatch.tap()
        // Opens in the reader.
        let reader = app.descendants(matching: .any)["reader"].firstMatch
        XCTAssertTrue(reader.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["1 / 2"].waitForExistence(timeout: 5))
        shoot("v1 reader")
        let part = reader.frame.width / 700
        reader.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 150 * part, dy: 135 * part)).press(forDuration: 1.5)
        let copyText = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["Copy", "복사하기"])).firstMatch
        XCTAssertTrue(copyText.waitForExistence(timeout: 5))
        shoot("v2 selected in the reader")
        app.buttons["펜"].firstMatch.tap()
        let page = app.descendants(matching: .any)["page"].firstMatch
        if !page.waitForExistence(timeout: 3) { app.buttons["펜"].firstMatch.tap() }
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            self.paperCorner(of: page).withOffset(CGVector(dx: x, dy: y))
        }
        // Underlines the top edge of the red box, which must stay under the ink when zooming.
        let scale = page.frame.width / 700
        point(100 * scale, 100 * scale).press(forDuration: 0.05, thenDragTo: point(300 * scale, 100 * scale))
        sleep(1)
        shoot("a PDF with ink")

        app.buttons["펜"].firstMatch.tap()
        XCTAssertTrue(app.buttons["형광펜"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["형광펜"].firstMatch.tap()
        point(500 * scale, 300 * scale).tap()
        XCTAssertTrue(app.buttons["형광펜"].firstMatch.waitForNonExistence(timeout: 5))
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
        app.buttons["더 보기"].firstMatch.tap()
        app.buttons["확대"].firstMatch.tap()
        sleep(1)
        shoot("c zoomed further")
        XCTAssertGreaterThan(percent(), pinched + 20)
        // The reader shows the same place at the same size, and gives it back.
        let before = percent()
        shoot("v3 canvas before reading")
        app.buttons["읽기"].tap()
        sleep(2)
        shoot("v4 reader at the same place")
        app.buttons["펜"].firstMatch.tap()
        sleep(1)
        shoot("v5 canvas again")
        XCTAssertLessThan(abs(percent() - before), 4)
        app.buttons["더 보기"].firstMatch.tap()
        app.buttons["너비에 맞추기"].tap()
        sleep(1)
        XCTAssertEqual(percent(), fitted)
        app.buttons["지우개"].tap()
        point(200 * scale, 60 * scale).press(forDuration: 0.05, thenDragTo: point(200 * scale, 120 * scale))
        shoot("d fitted, pen line erased")
        app.buttons["실행 취소"].tap()
        sleep(1)
        shoot("e erasing undone")

        app.buttons["스캔 글자 선택"].tap()
        point(112 * scale, 130 * scale).press(forDuration: 0.05, thenDragTo: point(300 * scale, 135 * scale))
        let copy = app.descendants(matching: .any)["복사"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        shoot("e text of the PDF")
        UIPasteboard.general.image = UIImage(systemName: "circle")
        copy.tap()
        sleep(1)
        XCTAssertTrue(UIPasteboard.general.hasStrings)

        app.buttons["PDF로 내보내기"].firstMatch.tap()
        sleep(3)
        shoot("e share")
        // Closes the share sheet.
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.95)).tap()
        sleep(1)
        app.buttons["노트 목록"].firstMatch.tap()
        XCTAssertTrue(app.buttons["note"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["note"].firstMatch.press(forDuration: 1.2)
        app.buttons["이름 변경"].firstMatch.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(" 2")
        app.alerts.buttons["저장"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Sample 2")).firstMatch.waitForExistence(timeout: 5))

        app.buttons["설정"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["변환 방법"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        shoot("f settings")
        app.buttons["완료"].tap()
        app.buttons["note"].firstMatch.tap()
        app.buttons["펜"].firstMatch.tap()
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        shoot("g portrait")
    }

    func testOpensNotesInTabs() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(Note(title: "First")), as: UTF8.self)
        app.launchArguments = ["-flipsPages", "<true/>"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        func shoot(_ name: String) {
            sleep(1)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        let tabs = app.buttons.matching(identifier: "tab")
        let close = app.buttons.matching(NSPredicate(format: "label == '탭 닫기'"))
        app.buttons["note"].firstMatch.tap()
        XCTAssertTrue(tabs.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(tabs.count, 1)
        app.buttons["노트 목록"].firstMatch.tap()
        shoot("t1 list with a tab")
        app.buttons["새 노트"].firstMatch.tap()
        app.buttons["줄 노트"].firstMatch.tap()
        XCTAssertTrue(app.buttons["1 / 1"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(tabs.count, 2)
        XCTAssertTrue(tabs.element(boundBy: 1).isSelected)
        app.buttons["페이지 추가"].firstMatch.tap()
        app.buttons["맨 끝에 빈 페이지 추가"].firstMatch.tap()
        XCTAssertTrue(app.buttons["2 / 2"].firstMatch.waitForExistence(timeout: 5))
        shoot("t2 two tabs")

        // Each tab keeps its tool and its page.
        app.buttons["지우개"].firstMatch.tap()
        tabs.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["2 / 2"].firstMatch.waitForNonExistence(timeout: 5))
        app.buttons["펜"].firstMatch.tap()
        shoot("t3 first tab")
        tabs.element(boundBy: 1).tap()
        XCTAssertTrue(app.buttons["2 / 2"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["지우개"].firstMatch.isSelected)

        // The chosen tab again renames the note.
        tabs.element(boundBy: 1).tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Second")
        app.alerts.buttons["저장"].tap()
        XCTAssertTrue(tabs.element(boundBy: 1).label.contains("Second") || app.buttons["Second"].waitForExistence(timeout: 5))

        // Closing a tab keeps the note, and shows the other one.
        close.element(boundBy: 1).tap()
        XCTAssertTrue(app.buttons["2 / 2"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(tabs.count, 1)
        XCTAssertTrue(tabs.firstMatch.isSelected)
        close.firstMatch.tap()
        XCTAssertTrue(app.buttons["note"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(tabs.count, 0)
        XCTAssertGreaterThan(app.buttons.matching(identifier: "note").count, 1)
    }

    func testAddsAndRemovesOwnColors() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(Note(title: "Colors")), as: UTF8.self)
        // A picked color, with more shortcuts than fit beside each other in portrait.
        let colors = [0, 0xE5202B] + (1...9).map { $0 * 0x1A0F13 }
        let tools = try JSONSerialization.data(withJSONObject: ["penColors": colors, "penColor": 0x8040C0, "kind": "pen"])
        app.launchArguments = ["-tools", "<" + tools.map { String(format: "%02x", $0) }.joined() + ">"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        func shoot(_ name: String) {
            sleep(1)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        app.buttons["note"].firstMatch.tap()
        let (others, own) = (app.buttons["다른 색"].firstMatch, app.buttons["내 색 8040C0"].firstMatch)
        XCTAssertTrue(others.waitForExistence(timeout: 10))
        XCTAssertFalse(own.exists)
        XCTAssertTrue(others.isSelected)
        // Asks when the colors are closed, and adds nothing without a yes.
        for answer in ["취소", "추가"] {
            others.tap()
            sleep(2)
            shoot("c1 colors \(answer)")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.9)).tap()
            XCTAssertTrue(app.alerts.buttons[answer].waitForExistence(timeout: 5))
            shoot("c1 asks")
            app.alerts.buttons[answer].tap()
            XCTAssertEqual(own.waitForExistence(timeout: 3), answer == "추가")
        }
        XCTAssertTrue(own.isSelected)
        XCTAssertFalse(others.isSelected)
        shoot("c2 shortcut")
        let black = app.buttons["검정"].firstMatch
        black.tap()
        XCTAssertTrue(black.isSelected)
        own.tap()
        own.tap()
        let remove = app.buttons["바로가기에서 삭제"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        shoot("c3 remove")
        remove.tap()
        XCTAssertTrue(own.waitForNonExistence(timeout: 5))
        // A shortcut gets the color that is touched among the system's colors.
        let second = app.buttons[String(format: "내 색 %06X", 2 * 0x1A0F13)].firstMatch
        second.tap()
        second.tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        sleep(2)
        remove.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 60, dy: -330)).tap()
        sleep(1)
        shoot("c3 changed")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.9)).tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 5))
        XCTAssertFalse(second.exists)

        // Only what is beside the tools scrolls.
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        shoot("c4 portrait")
        let tape = app.buttons["가림 테이프"].firstMatch
        let (tapeX, blackX) = (tape.frame.minX, black.frame.minX)
        let red = app.buttons["빨강"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        red.press(forDuration: 0.05, thenDragTo: red.withOffset(CGVector(dx: -150, dy: 0)))
        sleep(1)
        shoot("c5 scrolled")
        XCTAssertEqual(tape.frame.minX, tapeX, accuracy: 1)
        XCTAssertLessThan(black.frame.minX, blackX - 20)
    }

    /// The corner of the paper, below the space for the options of the tools.
    private func paperCorner(of page: XCUIElement) -> XCUICoordinate {
        page.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 0, dy: 56))
    }

    /// Opens a note and returns the app, points on its page, and a camera.
    private func open(_ note: Note, _ arguments: [String] = []) throws -> (app: XCUIApplication, point: (CGFloat, CGFloat) -> XCUICoordinate, shoot: (String) -> Void) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["NOTE_JSON"] = String(decoding: try JSONEncoder().encode(note), as: UTF8.self)
        app.launchArguments = arguments
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        app.buttons["note"].firstMatch.tap()
        let page = app.descendants(matching: .any)["page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        return (app, { self.paperCorner(of: page).withOffset(CGVector(dx: $0, dy: $1)) }, { name in
            sleep(1)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            self.add(shot)
        })
    }

    /// Text that reaches over the upper edge of a page is not cut off behind the options of the tools.
    func testShowsTextAboveThePageWhileTurning() throws {
        let second = Paper.pageHeight + Paper.gap
        let (app, _, shoot) = try open(
            Note(
                title: "Edge",
                formulas: [-50, second - 26].map { Formula(text: "IIIIII", ink: PKDrawing(), origin: CGPoint(x: 160, y: $0), fontSize: 60) },
                pageCount: 2, paper: .lined),
            ["-flipsPages", "<true/>", "-fingerDraws", "<false/>"])
        let page = app.descendants(matching: .any)["page"].firstMatch
        /// The number of black points in a strip between the undo buttons and the options.
        func black(_ rows: ClosedRange<CGFloat>) -> Int {
            let image = page.screenshot().image
            let size = CGSize(width: 100, height: rows.upperBound - rows.lowerBound)
            var bytes = [UInt8](repeating: 255, count: Int(size.width * size.height) * 4)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let strip = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(at: CGPoint(x: -130, y: -rows.lowerBound)) }
            guard let picture = strip.cgImage, let context = CGContext(
                data: &bytes, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: picture.width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
            context.draw(picture, in: CGRect(origin: .zero, size: size))
            return stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0] < 60 && bytes[$0 + 1] < 60 && bytes[$0 + 2] < 60 }.count
        }
        XCTAssertTrue(app.buttons["1 / 2"].firstMatch.waitForExistence(timeout: 5))
        shoot("e1 first page")
        XCTAssertGreaterThan(black(30...50), 20)
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6)).press(
            forDuration: 0.05, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.6)), withVelocity: .default, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.buttons["2 / 2"].firstMatch.waitForExistence(timeout: 5))
        shoot("e2 second page")
        XCTAssertGreaterThan(black(48...54), 5)
    }

    func testChoosesPaperAndColor() throws {
        let (app, point, shoot) = try open(Note(title: "Old"))
        app.buttons["노트 목록"].firstMatch.tap()
        app.buttons["새 노트"].firstMatch.tap()
        XCTAssertTrue(app.buttons["육각형 모눈"].firstMatch.waitForExistence(timeout: 5))
        shoot("q1 white papers")
        app.buttons["검은색"].firstMatch.tap()
        XCTAssertTrue(app.buttons["검은색"].firstMatch.isSelected)
        shoot("q2 black papers")
        app.buttons["육각형 모눈"].firstMatch.tap()
        let page = app.descendants(matching: .any)["page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        let pen = app.buttons["펜"].firstMatch
        if !pen.isSelected { pen.tap() }
        // Black would not be seen there.
        XCTAssertTrue(app.buttons["하양"].firstMatch.isSelected)
        point(150, 200).press(forDuration: 0.05, thenDragTo: point(500, 260))
        app.buttons["빨강"].firstMatch.tap()
        point(150, 300).press(forDuration: 0.05, thenDragTo: point(500, 360))
        shoot("q3 written on black")
        app.buttons["읽기"].firstMatch.tap()
        sleep(1)
        shoot("q4 read on black")
        pen.tap()
        app.buttons["더 보기"].firstMatch.tap()
        app.buttons["용지와 배경색"].firstMatch.tap()
        let cream = app.buttons["미색"].firstMatch
        XCTAssertTrue(cream.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["육각형 모눈"].firstMatch.isSelected)
        app.buttons["직접 고르기"].firstMatch.tap()
        sleep(1)
        shoot("q5 own color")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).tap()
        sleep(1)
        cream.tap()
        XCTAssertTrue(cream.isSelected)
        app.buttons["코넬 노트"].firstMatch.tap()
        XCTAssertTrue(cream.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["검정"].firstMatch.isSelected)
        // The white line is black now.
        shoot("q6 cream")
    }

    func testStickyNotes() throws {
        let (app, point, shoot) = try open(Note(title: "Sticky"))
        func item(_ name: String) -> XCUIElement { app.descendants(matching: .any)[name].firstMatch }
        // This writing is below the sticky note later.
        let pen = app.buttons["펜"].firstMatch
        if !pen.isSelected { pen.tap() }
        point(250, 330).press(forDuration: 0.05, thenDragTo: point(600, 330))
        app.buttons["포스트잇"].firstMatch.tap()
        app.buttons["포스트잇 분홍"].firstMatch.tap()
        shoot("n1 colors")
        app.buttons["포스트잇 노랑"].firstMatch.tap()
        point(400, 300).tap()
        XCTAssertTrue(item("접기").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["올가미"].firstMatch.isSelected)
        shoot("n2 placed")

        pen.tap()
        point(320, 240).press(forDuration: 0.05, thenDragTo: point(450, 250))
        point(320, 270).press(forDuration: 0.05, thenDragTo: point(450, 280))
        shoot("n3 written on it")
        app.buttons["올가미"].firstMatch.tap()
        point(480, 380).tap()
        XCTAssertTrue(item("접기").waitForExistence(timeout: 5))
        shoot("n4 picked")
        // It takes its writing along, and uncovers what was below.
        point(480, 380).press(forDuration: 0.05, thenDragTo: point(780, 440))
        XCTAssertTrue(item("접기").waitForExistence(timeout: 5))
        shoot("n5 moved")
        item("색").tap()
        item("하늘").tap()
        XCTAssertTrue(item("접기").waitForExistence(timeout: 5))
        item("접기").tap()
        XCTAssertTrue(item("접기").waitForNonExistence(timeout: 5))
        shoot("n6 folded")
        // With the pen it opens with a tap.
        pen.tap()
        point(590, 250).tap()
        shoot("n7 opened")
        app.buttons["올가미"].firstMatch.tap()
        point(790, 440).doubleTap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        // The page does not tell which text has the keyboard, so its keys are pressed.
        for key in ["n", "o", "t", "e"] { app.keyboards.firstMatch.keys[key].firstMatch.tap() }
        shoot("n8 typed")
        point(200, 200).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        for step in 1...3 { app.buttons["실행 취소"].firstMatch.tap(); shoot("n9 undone \(step)") }
    }

    /// As with the Pencil: a finger does not write, but moves the notes.
    func testAFingerMovesStickyNotes() throws {
        let (app, point, shoot) = try open(Note(title: "Finger", formulas: [
            Formula(text: "memo", ink: PKDrawing(), origin: CGPoint(x: 260, y: 190), fontSize: 30)
        ], cards: [Card(frame: CGRect(x: 200, y: 100, width: 220, height: 220), color: 0xFAE16B)]), ["-fingerDraws", "<false/>"])
        func item(_ name: String) -> XCUIElement { app.descendants(matching: .any)[name].firstMatch }
        let pen = app.buttons["펜"].firstMatch
        if !pen.isSelected { pen.tap() }
        shoot("m1 before")
        point(400, 300).press(forDuration: 0.05, thenDragTo: point(700, 400))
        shoot("m2 moved with the pen")
        XCTAssertFalse(item("접기").exists)
        // Also by the text on it, which goes along.
        point(590, 310).press(forDuration: 0.05, thenDragTo: point(790, 310))
        shoot("m3 moved by its text")
        // A drag moves a little less than the finger, which has to go some way before it counts.
        app.buttons["올가미"].firstMatch.tap()
        point(780, 370).tap()
        XCTAssertTrue(item("접기").waitForExistence(timeout: 5))
        item("접기").tap()
        XCTAssertTrue(item("접기").waitForNonExistence(timeout: 5))
        shoot("m4 folded")
        // One touch opens it, without a menu in between.
        point(682, 212).tap()
        XCTAssertFalse(item("펼치기").waitForExistence(timeout: 2))
        shoot("m5 opened")
        point(780, 370).tap()
        XCTAssertTrue(item("접기").waitForExistence(timeout: 5))
        point(300, 600).tap()
        XCTAssertTrue(item("접기").waitForNonExistence(timeout: 5))

        // With the pen a touch offers the same, and a drag still moves the note.
        pen.tap()
        point(780, 370).tap()
        XCTAssertTrue(item("접기").waitForExistence(timeout: 5))
        XCTAssertTrue(pen.isSelected)
        shoot("m6 touched with the pen")
        point(780, 370).press(forDuration: 0.05, thenDragTo: point(780, 470))
        XCTAssertTrue(item("접기").waitForNonExistence(timeout: 5))
        shoot("m7 moved after that")
        // Below its old place.
        point(780, 470).tap()
        XCTAssertTrue(item("접기").waitForExistence(timeout: 5))
        point(300, 600).tap()
        XCTAssertTrue(item("접기").waitForNonExistence(timeout: 5))
        point(780, 470).tap()
        XCTAssertTrue(item("접기").waitForExistence(timeout: 5))
        item("접기").tap()
        XCTAssertTrue(item("접기").waitForNonExistence(timeout: 5))
        shoot("m8 folded with the pen")
        XCTAssertTrue(pen.isSelected)
    }

    func testMovesTheOptionsAndDropsColors() throws {
        let (app, point, shoot) = try open(Note(title: "Drops", formulas: [
            Formula(text: "H₂O", ink: PKDrawing(), origin: CGPoint(x: 100, y: 200), fontSize: 50),
            Formula(text: "CCO", ink: PKDrawing(), origin: CGPoint(x: 300, y: 200), fontSize: 24, structure: ethanol)
        ]), ["-fingerDraws", "<false/>"])
        app.buttons["도형"].firstMatch.tap()
        point(800, 300).tap()
        sleep(1)
        point(1000, 550).tap()
        let pen = app.buttons["펜"].firstMatch
        pen.tap()
        func drop(_ color: String, _ place: XCUICoordinate) {
            app.buttons[color].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: place)
            sleep(1)
        }
        drop("빨강", point(130, 230))
        drop("파랑", point(360, 240))
        // In the middle of the shape.
        drop("초록", point(800, 300))
        shoot("d1 painted")
        XCTAssertTrue(app.buttons["검정"].firstMatch.isSelected)
        app.buttons["실행 취소"].firstMatch.tap()
        shoot("d2 shape undone")

        // Taken anywhere beside the colors, and let go near a side of the page.
        let options = app.descendants(matching: .any)["도구 막대"].firstMatch
        let undo = app.buttons["실행 취소"].firstMatch
        let (before, undoPlace) = (options.frame, undo.frame)
        XCTAssertGreaterThan(before.width, before.height)
        func move(to place: XCUICoordinate) {
            app.buttons["펜 종류"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: place)
            sleep(1)
        }
        move(to: point(60, 300))
        shoot("d3 options at the left")
        XCTAssertGreaterThan(options.frame.height, options.frame.width)
        XCTAssertLessThan(options.frame.midX, 60)
        // They still work there, and a color is taken out of them too.
        app.buttons["빨강"].firstMatch.tap()
        XCTAssertTrue(app.buttons["빨강"].firstMatch.isSelected)
        drop("파랑", point(800, 300))
        shoot("d4 painted from the left")
        pen.tap()
        XCTAssertTrue(app.sliders.firstMatch.waitForExistence(timeout: 5))
        shoot("d5 kinds of pens there")
        point(600, 560).tap()
        app.buttons["지우개"].firstMatch.tap()
        shoot("d6 eraser at the left")
        app.buttons["문지른 만큼"].firstMatch.tap()
        XCTAssertTrue(app.buttons["문지른 만큼"].firstMatch.isSelected)
        pen.tap()
        move(to: point(1120, 300))
        shoot("d7 options at the right")
        XCTAssertGreaterThan(options.frame.midX, 1100)
        XCTAssertGreaterThan(options.frame.height, options.frame.width)
        move(to: point(600, 600))
        shoot("d8 options at the bottom")
        XCTAssertGreaterThan(options.frame.midY, 700)
        XCTAssertGreaterThan(options.frame.width, options.frame.height)
        XCTAssertEqual(undo.frame, undoPlace)
        for tool in ["올가미", "도형", "구조식 그리기", "가림 테이프", "포스트잇"] {
            app.buttons[tool].firstMatch.tap()
            shoot("d9 \(tool)")
        }
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH '니다.'")).count, 0)
    }

    /// Shapes, texts and structures that reach under a sticky note, folded too.
    func testStickyNotesStayOnTop() throws {
        let (app, point, shoot) = try open(Note(title: "Top", formulas: [
            Formula(text: "reaches under the note", ink: PKDrawing(), origin: CGPoint(x: 100, y: 150), fontSize: 40),
            Formula(text: "folded", ink: PKDrawing(), origin: CGPoint(x: 800, y: 150), fontSize: 40)
        ], cards: [
            Card(frame: CGRect(x: 400, y: 100, width: 260, height: 260), color: 0xFAE16B),
            Card(frame: CGRect(x: 820, y: 150, width: 260, height: 260), color: 0xFFA3A8, ink: PKDrawing())
        ]), ["-fingerDraws", "<false/>"])
        app.buttons["도형"].firstMatch.tap()
        point(250, 480).tap()
        shoot("t1 shape beside it")
        // Over the left side of the note, and let go with a tap beside it.
        point(250, 480).press(forDuration: 0.05, thenDragTo: point(375, 300))
        shoot("t2 held over it")
        point(900, 560).tap()
        sleep(1)
        shoot("t3 below it")
        // Its visible part can still be taken.
        point(350, 300).tap()
        shoot("t4 taken again")
        point(350, 300).press(forDuration: 0.05, thenDragTo: point(200, 480))
        point(900, 560).tap()
        sleep(1)
        shoot("t5 beside it again")
    }

    func testErasesTapesAndOnlyTheHighlighter() throws {
        let (app, point, shoot) = try open(Note(title: "Erase", tapes: [Tape(frame: CGRect(x: 300, y: 100, width: 200, height: 60))]))
        let (pen, eraser) = (app.buttons["펜"].firstMatch, app.buttons["지우개"].firstMatch)
        if !pen.isSelected { pen.tap() }
        point(200, 300).press(forDuration: 0.05, thenDragTo: point(700, 300))
        // Runs below the tape.
        point(100, 130).press(forDuration: 0.05, thenDragTo: point(700, 130))
        pen.tap()
        app.buttons["형광펜"].firstMatch.tap()
        point(850, 600).tap()
        point(200, 320).press(forDuration: 0.05, thenDragTo: point(700, 320))
        shoot("o1 written")
        eraser.tap()
        app.buttons["형광펜만"].firstMatch.tap()
        point(400, 220).press(forDuration: 0.05, thenDragTo: point(420, 420))
        shoot("o2 highlighter erased")
        app.buttons["가림 테이프"].firstMatch.tap()
        let show = app.buttons["모두 보기"].firstMatch
        XCTAssertTrue(show.isEnabled)
        shoot("o3 tape options")
        eraser.tap()
        app.buttons["획 단위"].firstMatch.tap()
        point(400, 110).press(forDuration: 0.05, thenDragTo: point(420, 150))
        shoot("o4 tape rubbed off")
        app.buttons["가림 테이프"].firstMatch.tap()
        XCTAssertFalse(show.isEnabled)
        app.buttons["실행 취소"].firstMatch.tap()
        XCTAssertTrue(show.isEnabled)
    }

    func testDrawsAGraph() throws {
        let (app, point, shoot) = try open(Note(title: "Graph", formulas: [
            Formula(text: "level", ink: PKDrawing(), origin: CGPoint(x: 60, y: 80), fontSize: 24)
        ]))
        app.buttons["그래프 그리기"].firstMatch.tap()
        // By its identifier only, because its heading has the same words.
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == '함수식'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let insert = app.buttons["넣기"].firstMatch
        XCTAssertFalse(insert.isEnabled)
        field.tap()
        field.typeText("y = x^2 - 2x +")
        XCTAssertFalse(insert.isEnabled)
        field.typeText(" 1")
        shoot("h1 preview")
        XCTAssertTrue(insert.isEnabled)
        insert.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        shoot("h2 on the page")
        // Moved until it is nearly level with the text, and held there.
        let middle = app.descendants(matching: .any)["page"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: -120, dy: 30)), withVelocity: .default, thenHoldForDuration: 1)
        shoot("h3 moved")
        let edit = app.descendants(matching: .any)["편집"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "y = x^2 - 2x + 1")
        app.buttons["취소"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        // A text that is dragged stops where it is level.
        point(80, 95).press(forDuration: 0.05, thenDragTo: point(200, 200))
        shoot("h4 text moved")
    }

    func testPutsAPhotoOnThePage() throws {
        let (app, _, shoot) = try open(Note(title: "Photo"))
        app.buttons["사진 넣기"].firstMatch.tap()
        // The system's picker, whose pictures are called by their kind and date.
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo,' OR label BEGINSWITH '사진,'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 30))
        shoot("p1 picker")
        photo.tap()
        XCTAssertTrue(app.descendants(matching: .any)["잘라내기"].firstMatch.waitForExistence(timeout: 30))
        shoot("p2 on the page")
    }

    func testShowsTwoNotesBesideEachOther() throws {
        let (app, _, shoot) = try open(Note(title: "First"))
        app.buttons["노트 목록"].firstMatch.tap()
        app.buttons["새 노트"].firstMatch.tap()
        app.buttons["줄 노트"].firstMatch.tap()
        let pages = app.descendants(matching: .any).matching(identifier: "page")
        XCTAssertTrue(pages.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(pages.count, 1)
        app.buttons["나란히 보기"].firstMatch.tap()
        // Not its tab, which has the same name.
        app.buttons.matching(NSPredicate(format: "label == 'First' AND identifier != 'tab'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["나란히 보기 끝내기"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(pages.count, 2)
        let pens = app.buttons.matching(NSPredicate(format: "label == '펜'"))
        XCTAssertEqual(pens.count, 2)
        if !pens.element(boundBy: 0).isSelected { pens.element(boundBy: 0).tap() }
        func draw(_ page: Int) {
            let start = pages.element(boundBy: page).coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 120, dy: 40)))
        }
        draw(0)
        draw(1)
        shoot("w1 beside")
        // Undo belongs to its own note.
        app.buttons.matching(NSPredicate(format: "label == '실행 취소'")).element(boundBy: 0).tap()
        shoot("w2 left undone")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        shoot("w3 portrait")
        XCTAssertEqual(pages.count, 2)
        XCTAssertGreaterThan(pages.element(boundBy: 1).frame.minY, pages.element(boundBy: 0).frame.minY + 100)
        app.buttons["나란히 보기 끝내기"].firstMatch.tap()
        XCTAssertEqual(pages.count, 1)
        shoot("w4 alone again")
    }
}
