import PencilKit
import XCTest

final class InkProbe: XCTestCase {
    func testInks() {
        for ink in [PKInk.InkType.pen, .monoline, .fountainPen, .pencil] {
            print("WIDTH \(ink.rawValue) default \(ink.defaultWidth) range \(ink.validWidthRange)")
        }
    }
}
