import PencilKit
import XCTest

final class InkProbe: XCTestCase {
    func testInks() {
        let straight = (0...30).map { CGPoint(x: 50 + CGFloat($0) * 10, y: 100) }
        let tripled = [straight[0], straight[0]] + straight + [straight[30], straight[30]]
        for ink in [PKInk.InkType.pen, .monoline, .fountainPen, .pencil] {
            for (shape, places) in [("plain", straight), ("tripled", tripled)] {
                for width in [ink.defaultWidth, 1, 3, 6] as [CGFloat] {
                    for (force, altitude) in [(1, CGFloat.pi / 2), (0, CGFloat.pi / 2), (1, 0.9)] as [(CGFloat, CGFloat)] {
                        let points = places.enumerated().map { index, place in
                            PKStrokePoint(
                                location: place, timeOffset: Double(index) * 0.01, size: CGSize(width: width, height: width),
                                opacity: 1, force: force, azimuth: 0, altitude: altitude)
                        }
                        let stroke = PKStroke(
                            ink: PKInk(ink, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
                        let image = PKDrawing(strokes: [stroke]).image(from: CGRect(x: 0, y: 0, width: 400, height: 200), scale: 1)
                        var bytes = [UInt8](repeating: 0, count: 400 * 200 * 4)
                        let context = CGContext(
                            data: &bytes, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 1600,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                        context.draw(image.cgImage!, in: CGRect(x: 0, y: 0, width: 400, height: 200))
                        let shown = stride(from: 3, to: bytes.count, by: 4).filter { bytes[$0] > 60 }.count
                        print("PROBE \(ink.rawValue) \(shape) w\(width) f\(force) a\(altitude) shown \(shown) bounds \(stroke.renderBounds)")
                    }
                }
            }
        }
    }
}
