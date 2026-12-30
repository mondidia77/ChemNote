import PencilKit
import UIKit.UIGestureRecognizerSubclass

/// What a rough drawing was meant to be: a line, an arrow, a chain, a ring, a box or a circle.
struct CleanShape {
    var points: [CGPoint]
    /// Sharp corners at the points, or a smooth curve through them.
    var hasCorners = true

    /// The shape after the tip, which rested at `held`, was dragged to `tip`. Nil when nothing would be left of it.
    /// The end of a line or arrow follows the tip, and anything else keeps its proportions.
    func resized(from held: CGPoint, to tip: CGPoint) -> CleanShape? {
        let start = points[0]
        if points.count == 2 {
            return distance(start, tip) < 10 ? nil : CleanShape(points: [start, level(from: start, to: tip)])
        }
        if points.count == 5, points[1] == points[3] {
            // It was held at the end of the head, not at its tip.
            let end = CGPoint(x: points[1].x + tip.x - held.x, y: points[1].y + tip.y - held.y)
            guard distance(start, end) >= 10 else { return nil }
            return CleanShape(arrowFrom: start, to: end, head: min(distance(points[1], points[2]), distance(start, end) / 2))
        }
        let box = bounds(points)
        let isClosed = !hasCorners || start == points[points.count - 1]
        let center = isClosed ? CGPoint(x: box.midX, y: box.midY) : start
        guard distance(center, held) > 1 else { return nil }
        let scale = distance(center, tip) / distance(center, held)
        guard scale * hypot(box.width, box.height) >= 10 else { return nil }
        return applying(CGAffineTransform(translationX: center.x, y: center.y).scaledBy(x: scale, y: scale)
            .translatedBy(x: -center.x, y: -center.y))
    }

    func applying(_ transform: CGAffineTransform) -> CleanShape {
        CleanShape(points: points.map { $0.applying(transform) }, hasCorners: hasCorners)
    }

    /// Looks like the rough stroke when there is one, and has its coordinates. How wide and dark ink is also depends on how the pen was held.
    func stroke(with tool: PKInkingTool, like rough: PKStroke? = nil) -> PKStroke {
        let typical = rough.flatMap { stroke -> PKStrokePoint? in
            let points = stroke.path.sorted { $0.size.width < $1.size.width }
            return points.isEmpty ? nil : points[points.count / 2]
        }
        var locations = points
        if hasCorners {
            // The path is a spline. It only reaches a point that is there three times.
            locations = [points[0], points[0]]
            for (start, end) in zip(points, points.dropFirst()) {
                let steps = max(Int(distance(start, end) / 10), 1)
                for step in 0..<steps {
                    let part = CGFloat(step) / CGFloat(steps)
                    locations.append(CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part))
                }
                locations += [end, end]
            }
            locations.append(points[points.count - 1])
        }
        let controlPoints = locations.enumerated().map { index, location in
            PKStrokePoint(
                location: location, timeOffset: Double(index) * 0.01,
                size: typical?.size ?? CGSize(width: tool.width, height: tool.width), opacity: typical?.opacity ?? 1,
                force: typical?.force ?? 1, azimuth: typical?.azimuth ?? 0, altitude: typical?.altitude ?? .pi / 2)
        }
        return PKStroke(
            ink: rough?.ink ?? PKInk(tool.inkType, color: tool.color),
            path: PKStrokePath(controlPoints: controlPoints, creationDate: Date()), transform: rough?.transform ?? .identity)
    }
}

/// Nil when the drawing is no shape, such as a letter or a curved arrow.
func cleanShape(_ raw: [CGPoint]) -> CleanShape? {
    let points = evenly(raw)
    guard let first = points.first, let last = points.last, points.count > 2 else { return nil }
    let box = bounds(points)
    let size = hypot(box.width, box.height)
    guard size >= 30 else { return nil }
    if distance(first, last) < 0.15 * length(points) { return closedShape(points, box: box, size: size) }

    let corners = simplify(points, tolerance: 0.04 * size)
    if corners.count == 2 { return CleanShape(points: [first, level(from: first, to: last)]) }
    if let arrow = arrow(corners) { return arrow }
    // A curve also becomes corners, but those are blunt or far away from it.
    let isChain = corners.count <= 12
        && corners.indices.dropFirst().dropLast().allSatisfy { turn(corners[$0 - 1], corners[$0], corners[$0 + 1]) > 0.44 }
        && averageDistance(points, to: corners) < 0.018 * size
    if isChain { return CleanShape(points: corners) }
    // A long line drawn by hand is often a little bent.
    return simplify(points, tolerance: 0.08 * size).count == 2 ? CleanShape(points: [first, level(from: first, to: last)]) : nil
}

/// Drawn in one go: along the shaft to the tip, back along one side of the head, to the tip and along the other side.
private func arrow(_ corners: [CGPoint]) -> CleanShape? {
    guard corners.count == 5 else { return nil }
    let (start, tip) = (corners[0], corners[1])
    let sides = [distance(tip, corners[2]), distance(corners[3], corners[4])]
    let longest = max(sides[0], sides[1])
    guard distance(start, tip) > 1.5 * longest, distance(tip, corners[3]) < 0.5 * longest else { return nil }
    let back = atan2(start.y - tip.y, start.x - tip.x)
    let angles = [corners[2], corners[4]].map { remainder(atan2($0.y - tip.y, $0.x - tip.x) - back, 2 * .pi) }
    guard angles[0] * angles[1] < 0, angles.allSatisfy({ abs($0) < 1.4 }) else { return nil }
    return CleanShape(arrowFrom: start, to: tip, head: (sides[0] + sides[1]) / 2)
}

private extension CleanShape {
    init(arrowFrom start: CGPoint, to tip: CGPoint, head: CGFloat) {
        let end = level(from: start, to: tip)
        let shaft = atan2(start.y - end.y, start.x - end.x)
        func side(_ angle: CGFloat) -> CGPoint {
            CGPoint(x: end.x + head * cos(shaft + angle), y: end.y + head * sin(shaft + angle))
        }
        self.init(points: [start, end, side(0.5), end, side(-0.5)])
    }
}

/// A shape that was noticed while its stroke is still being drawn, in the coordinates of the touches.
struct HeldShape {
    let shape: CleanShape
    /// Where the stroke began, and where the tip rested.
    let start: CGPoint
    let held: CGPoint
    /// Set once the tip is dragged on.
    var resized: CleanShape?
}

private func closedShape(_ points: [CGPoint], box: CGRect, size: CGFloat) -> CleanShape? {
    let far = points.indices.max { distance(points[0], points[$0]) < distance(points[0], points[$1]) } ?? 0
    let halves = [Array(points[...far]), Array(points[far...])]
    var ring: [CGPoint] = halves.flatMap { Array(simplify($0, tolerance: 0.03 * size).dropLast()) }
    // The drawing can begin in the middle of a side, and a corner can be round.
    while ring.count > 2 {
        let count = ring.count
        if let index = (0..<count).first(where: { distance(ring[$0], ring[($0 + 1) % count]) < 0.1 * size }) {
            let next = (index + 1) % count
            ring[index] = CGPoint(x: (ring[index].x + ring[next].x) / 2, y: (ring[index].y + ring[next].y) / 2)
            ring.remove(at: next)
            continue
        }
        let turns = (0..<count).map { turn(ring[($0 + count - 1) % count], ring[$0], ring[($0 + 1) % count]) }
        guard let flattest = turns.indices.min(by: { turns[$0] < turns[$1] }), turns[flattest] < 0.44 else { break }
        ring.remove(at: flattest)
    }

    var (width, height) = (box.width / 2, box.height / 2)
    let ringError: CGFloat = ring.count > 2 ? averageDistance(points, to: ring + [ring[0]]) : .infinity
    var roundError = CGFloat.infinity
    if min(width, height) > 0.2 * max(width, height) {
        let errors = points.map { abs(hypot(($0.x - box.midX) / width, ($0.y - box.midY) / height) - 1) }
        roundError = errors.reduce(0, +) / CGFloat(errors.count) * (width + height) / 2
    }
    if roundError < 1.3 * ringError || ring.count > 8 {
        guard roundError < 0.06 * (width + height) else { return nil }
        if abs(width - height) < 0.15 * max(width, height) {
            width = (width + height) / 2
            height = width
        }
        // Goes past the start, so that no gap stays there.
        let circle = (0..<67).map { step in
            let angle = CGFloat(step) * 2 * .pi / 64
            return CGPoint(x: box.midX + width * cos(angle), y: box.midY + height * sin(angle))
        }
        return CleanShape(points: circle, hasCorners: false)
    }
    guard ringError < 0.03 * size else { return nil }
    let corners = regular(ring) ?? rectangle(ring) ?? ring
    return CleanShape(points: corners + [corners[0]])
}

/// The ring with equal sides, such as benzene, upright when it nearly was. Nil for four corners, and when a corner points inward.
private func regular(_ ring: [CGPoint]) -> [CGPoint]? {
    let count = CGFloat(ring.count)
    let turnsRight = ring.indices.map { index -> Bool in
        let (a, b, c) = (ring[index], ring[(index + 1) % ring.count], ring[(index + 2) % ring.count])
        return (b.x - a.x) * (c.y - b.y) > (b.y - a.y) * (c.x - b.x)
    }
    guard ring.count != 4, Set(turnsRight).count == 1 else { return nil }
    let center = CGPoint(x: ring.reduce(0) { $0 + $1.x } / count, y: ring.reduce(0) { $0 + $1.y } / count)
    let radius = ring.reduce(0) { $0 + distance($1, center) } / count
    // Multiplied by the number of corners, the directions of all corners are the same.
    let angles: [CGFloat] = ring.map { atan2($0.y - center.y, $0.x - center.x) * count }
    let (up, side): (CGFloat, CGFloat) = (angles.reduce(0) { $0 + sin($1) }, angles.reduce(0) { $0 + cos($1) })
    var rotation = atan2(up, side) / count
    // With a corner or a side at the top.
    let step = 2 * CGFloat.pi / count
    for upright in [-CGFloat.pi / 2, -CGFloat.pi / 2 + step / 2] where abs(remainder(rotation - upright, step)) < 0.21 {
        rotation = upright
        break
    }
    return ring.indices.map { index in
        let angle = rotation + CGFloat(index) * step
        return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
    }
}

private func rectangle(_ ring: [CGPoint]) -> [CGPoint]? {
    guard ring.count == 4, ring.indices.allSatisfy({ index in
        let next = ring[(index + 1) % 4]
        return abs(remainder(atan2(next.y - ring[index].y, next.x - ring[index].x), .pi / 2)) < 0.21
    }) else { return nil }
    let (x, y) = (ring.map(\.x).sorted(), ring.map(\.y).sorted())
    let (left, top) = ((x[0] + x[1]) / 2, (y[0] + y[1]) / 2)
    var (width, height) = ((x[2] + x[3]) / 2 - left, (y[2] + y[3]) / 2 - top)
    if abs(width - height) < 0.1 * max(width, height) {
        width = (width + height) / 2
        height = width
    }
    return [
        CGPoint(x: left, y: top), CGPoint(x: left + width, y: top),
        CGPoint(x: left + width, y: top + height), CGPoint(x: left, y: top + height)
    ]
}

// MARK: Geometry

private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

private func length(_ points: [CGPoint]) -> CGFloat {
    zip(points, points.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
}

private func bounds(_ points: [CGPoint]) -> CGRect {
    let (x, y) = (points.map(\.x), points.map(\.y))
    guard let left = x.min(), let right = x.max(), let top = y.min(), let bottom = y.max() else { return .zero }
    return CGRect(x: left, y: top, width: right - left, height: bottom - top)
}

/// The same line with points at equal distances, however fast each part was drawn.
private func evenly(_ raw: [CGPoint]) -> [CGPoint] {
    let step = length(raw) / 200
    guard let first = raw.first, let last = raw.last, step > 0 else { return raw }
    var points = [first]
    var rest = step
    for (start, end) in zip(raw, raw.dropFirst()) {
        let part = distance(start, end)
        var done: CGFloat = 0
        while part - done >= rest {
            done += rest
            rest = step
            points.append(CGPoint(x: start.x + (end.x - start.x) * done / part, y: start.y + (end.y - start.y) * done / part))
        }
        rest -= part - done
    }
    if distance(points[points.count - 1], last) > step / 2 { points.append(last) }
    return points
}

/// The end of a nearly level or upright line, moved to make it exactly so.
private func level(from start: CGPoint, to end: CGPoint) -> CGPoint {
    let angle = atan2(end.y - start.y, end.x - start.x)
    let off = remainder(angle, .pi / 2)
    // About 7 degrees. The bonds of a chain are 30 degrees off.
    guard abs(off) < 0.12 else { return end }
    let length = distance(start, end)
    return CGPoint(x: start.x + length * cos(angle - off), y: start.y + length * sin(angle - off))
}

/// How far the direction changes at `corner`, from 0 to pi.
private func turn(_ before: CGPoint, _ corner: CGPoint, _ after: CGPoint) -> CGFloat {
    let arriving = atan2(corner.y - before.y, corner.x - before.x)
    let leaving = atan2(after.y - corner.y, after.x - corner.x)
    return abs(remainder(leaving - arriving, 2 * .pi))
}

private func distance(_ point: CGPoint, from start: CGPoint, to end: CGPoint) -> CGFloat {
    let (x, y) = (end.x - start.x, end.y - start.y)
    let square = x * x + y * y
    guard square > 0 else { return distance(point, start) }
    let part = min(max(((point.x - start.x) * x + (point.y - start.y) * y) / square, 0), 1)
    return distance(point, CGPoint(x: start.x + x * part, y: start.y + y * part))
}

private func averageDistance(_ points: [CGPoint], to line: [CGPoint]) -> CGFloat {
    var sum: CGFloat = 0
    for point in points {
        sum += zip(line, line.dropFirst()).map { distance(point, from: $0, to: $1) }.min() ?? 0
    }
    return sum / CGFloat(points.count)
}

/// Ramer–Douglas–Peucker: leaves out the points that are close to the line between others.
private func simplify(_ points: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
    guard points.count > 2, let first = points.first, let last = points.last else { return points }
    let distances = points.map { distance($0, from: first, to: last) }
    guard let far = distances.indices.max(by: { distances[$0] < distances[$1] }), distances[far] > tolerance else {
        return [first, last]
    }
    let start = simplify(Array(points[...far]), tolerance: tolerance)
    return Array(start.dropLast()) + simplify(Array(points[far...]), tolerance: tolerance)
}

/// How far the drawing leaves the straight line between its ends, compared with its size.
private func bend(_ points: [CGPoint]) -> CGFloat {
    guard let first = points.first, let last = points.last else { return 0 }
    let box = bounds(points)
    return (points.map { distance($0, from: first, to: last) }.max() ?? 0) / max(hypot(box.width, box.height), 1)
}

/// What happened to the last strokes, shown in the settings. Only kept until the app is closed.
@MainActor
enum ShapeLog {
    private(set) static var lines: [String] = []

    static func add(_ points: [CGPoint], noticed: Bool, rest: TimeInterval, result: String) {
        let box = bounds(points)
        lines.insert(
            "감지 \(noticed ? "O" : "X") · 멈춤 \(String(format: "%.2f", rest))초 · 크기 \(Int(hypot(box.width, box.height)))"
                + " · 휨 \(Int(bend(points) * 100))% · \(result)", at: 0)
        lines = Array(lines.prefix(8))
    }

    static func add(_ line: String) { lines = Array(([line] + lines).prefix(8)) }
}

// MARK: Noticing the hold

/// How long the tip stayed within `radius` of where the stroke ends, before it was lifted.
func restTime(of stroke: PKStroke, until lifted: Date, radius: CGFloat) -> TimeInterval {
    guard let end = stroke.path.last?.location,
          let arrived = stroke.path.reversed().prefix(while: { distance($0.location, end) <= radius }).last else { return 0 }
    return lifted.timeIntervalSince(stroke.path.creationDate) - arrived.timeOffset
}

/// Watches a stroke without taking part in it, and reports it when the tip rests before it is lifted.
final class HoldRecognizer: UIGestureRecognizer {
    /// Gets the stroke so far, in the coordinates of `space`. Returns whether that was enough, so that the rest does not matter.
    var onHold: ([CGPoint]) -> Bool = { _ in false }
    /// Gets the place of the tip in the same coordinates, or nil once it is gone.
    var onMove: (CGPoint?) -> Void = { _ in }
    weak var space: UIView?
    /// Everything on the screen, also a resting palm.
    private var down: Set<UITouch> = []
    /// The one that draws.
    private var tip: UITouch?
    private var isDone = false
    private var points: [CGPoint] = []
    private var rest = CGPoint.zero
    private var timer: Timer?

    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        down.formUnion(touches)
        // The palm can land before or after the Pencil.
        if tip?.type == .pencil { return }
        stop()
        // Two fingers scroll or zoom.
        guard let touch = touches.first(where: { $0.type == .pencil }) ?? (down.count == 1 ? down.first : nil) else { return }
        tip = touch
        points = [touch.location(in: space)]
        rest = touch.location(in: nil)
        onMove(points[0])
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tip, touches.contains(tip) else { return }
        let place = tip.location(in: space)
        onMove(place)
        guard !isDone else { return }
        points.append(place)
        let location = tip.location(in: nil)
        // A resting hand still trembles.
        guard hypot(location.x - rest.x, location.y - rest.y) > 6 else { return }
        rest = location
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isDone = self.onHold(self.points)
            }
        }
        // The default mode stands still while a scroll view, such as the canvas, follows a touch.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }

    private func lift(_ touches: Set<UITouch>) {
        down.subtract(touches)
        if let tip, touches.contains(tip) { stop() }
        // Not before, or the next stroke is missed while the palm stays down.
        if down.isEmpty { state = .failed }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        points = []
        isDone = false
        guard tip != nil else { return }
        tip = nil
        onMove(nil)
    }

    override func reset() {
        super.reset()
        stop()
        down = []
    }
}
