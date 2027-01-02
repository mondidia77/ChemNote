import PencilKit
import SwiftUI

/// The pictures that were shown last. Pages are also drawn on background threads, which this allows.
private let photos = NSCache<NSUUID, UIImage>()

extension Card {
    /// Where that is what it covers.
    var areaBelow: CGRect {
        let ink = inkBelow?.bounds ?? .null
        return (textsBelow ?? []).reduce(ink) { $0.union($1.layout?.frame ?? .null) }
    }

    func drawBelow(in area: CGRect, scale: CGFloat, onDark: Bool) {
        guard areaBelow.intersects(area) else { return }
        inkBelow?.ink(in: area, scale: scale).draw(in: area)
        textsBelow?.forEach { $0.draw(onDark: onDark) }
    }

    /// Draws a part of the page with the card and what it covers.
    func drawOnPage(in area: CGRect, scale: CGFloat, onDark: Bool) {
        drawBelow(in: area, scale: scale, onDark: onDark)
        if shown.intersects(area) { draw(in: shown) }
    }

    /// Draws it into the current context.
    func draw(in area: CGRect) {
        if let color {
            UIColor(Color(hex: color)).setFill()
            guard isFolded else { return UIBezierPath(roundedRect: area, cornerRadius: 4).fill() }
            // A small note with its lower left corner turned up.
            let box = area.insetBy(dx: 3, dy: 3)
            let fold = box.width * 0.35
            let corner = CGPoint(x: box.minX + fold, y: box.maxY - fold)
            let note = UIBezierPath()
            note.move(to: box.origin)
            note.addLine(to: CGPoint(x: box.maxX, y: box.minY))
            note.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
            note.addLine(to: CGPoint(x: corner.x, y: box.maxY))
            note.addLine(to: CGPoint(x: box.minX, y: corner.y))
            note.close()
            note.fill()
            note.move(to: CGPoint(x: box.minX, y: corner.y))
            note.addLine(to: corner)
            note.addLine(to: CGPoint(x: corner.x, y: box.maxY))
            note.lineWidth = 2
            note.lineJoinStyle = .round
            UIColor.darkGray.setStroke()
            note.stroke()
        } else if let graph {
            graph.draw(in: area)
            UIColor.systemGray4.setStroke()
            UIBezierPath(rect: area.insetBy(dx: 0.5, dy: 0.5)).stroke()
        } else if let photo {
            if let image = photos.object(forKey: photo as NSUUID) ?? UIImage(contentsOfFile: Self.photoURL(photo).path) {
                photos.setObject(image, forKey: photo as NSUUID)
                image.draw(in: area)
            } else {
                UIColor.systemGray5.setFill()
                UIRectFill(area)
            }
        }
    }

    /// Keeps a picture in a file of its own, as large as a page can show it.
    static func savePhoto(_ data: Data) throws -> (id: UUID, size: CGSize) {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else {
            throw AppError(errorDescription: "이 사진을 열 수 없습니다.")
        }
        let scale = min(2400 / max(image.size.width, image.size.height), 1)
        let size = CGSize(width: (image.size.width * scale).rounded(.up), height: (image.size.height * scale).rounded(.up))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        let id = UUID()
        try small.write(to: photoURL(id), options: .atomic)
        return (id, size)
    }
}

/// Whether something is written on a card and not on the paper.
func liesOnCard(_ place: CGRect, in cards: [Card]?) -> Bool {
    cards?.contains { !$0.isFolded && $0.frame.contains(CGPoint(x: place.midX, y: place.midY)) } == true
}

/// The open sticky notes that lie on a text. Not the one it is written on, nor those below that.
func notes(over text: CGRect, in cards: [Card]?) -> [CGRect] {
    let notes = (cards ?? []).filter { $0.color != nil && !$0.isFolded && $0.frame.intersects(text) }.map(\.frame)
    let own = notes.lastIndex { $0.contains(CGPoint(x: text.midX, y: text.midY)) }
    return Array(notes[(own.map { $0 + 1 } ?? 0)...])
}

/// All of an area but the sticky notes on it.
func uncovered(_ area: CGRect, by notes: [CGRect]) -> CGPath {
    notes.reduce(CGPath(rect: area, transform: nil)) { $0.subtracting(CGPath(rect: $1, transform: nil)) }
}

/// Sticky notes stay above everything that is not written on them.
extension Sheet {
    /// Lays a card on the page, but pictures and graphs below the sticky notes.
    mutating func put(_ card: Card) {
        let first = card.color == nil ? cards.firstIndex { $0.color != nil } : nil
        cards.insert(card, at: first ?? cards.count)
        lay(card.id)
    }

    /// Puts a shape below the sticky note it reaches over, unless it lies on that. Returns whether it did.
    mutating func tuck(_ shape: [Int]) -> Bool {
        let strokes = drawing.strokes
        guard let index = cards.lastIndex(where: { card in
            card.color != nil && !card.isFolded && shape.contains { strokes[$0].crosses(card.frame) }
        }) else { return false }
        let (note, area) = (cards[index].frame, shape.reduce(CGRect.null) { $0.union(strokes[$1].renderBounds) })
        if note.contains(CGPoint(x: area.midX, y: area.midY)), area.width <= note.width, area.height <= note.height { return false }
        cards[index].inkBelow = PKDrawing(strokes: (cards[index].inkBelow?.strokes ?? []) + shape.map { strokes[$0] })
        drawing = PKDrawing(strokes: strokes.indices.filter { !shape.contains($0) }.map { strokes[$0] })
        return true
    }

    /// Takes the shape at a point out from below a sticky note. Returns its strokes, or none when no part of it was there.
    mutating func pull(at point: CGPoint, within radius: CGFloat) -> [Int] {
        for index in cards.indices.reversed() where cards[index].color != nil {
            guard let below = cards[index].inkBelow?.strokes else { continue }
            let shape = PKDrawing(strokes: below + drawing.strokes).shape(at: point, within: radius)
            let hidden = shape.filter { $0 < below.count }
            guard !hidden.isEmpty else { continue }
            cards[index].inkBelow = PKDrawing(strokes: below.indices.filter { !hidden.contains($0) }.map { below[$0] })
            let count = drawing.strokes.count
            drawing = PKDrawing(strokes: drawing.strokes + hidden.map { below[$0] })
            return shape.filter { $0 >= below.count }.map { $0 - below.count } + Array(count..<count + hidden.count)
        }
        return []
    }
}

final class CardView: UIView {
    let card: Card

    init(card: Card) {
        self.card = card
        super.init(frame: card.shown)
        backgroundColor = .clear
        contentMode = .redraw
        isUserInteractionEnabled = false
        // The canvas enlarges this view, and lines must stay sharp.
        contentScaleFactor = card.graph == nil ? 2 : 4
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ rect: CGRect) { card.draw(in: bounds) }
}

/// How far something has to be moved to be level with others nearby, and the lines that show what it is level with.
func aligned(_ frame: CGRect, with others: [CGRect], within reach: CGFloat) -> (shift: CGPoint, lines: [(CGPoint, CGPoint)]) {
    func columns(_ box: CGRect) -> [CGFloat] { [box.minX, box.midX, box.maxX] }
    func rows(_ box: CGRect) -> [CGFloat] { [box.minY, box.midY, box.maxY] }
    /// The smallest move that puts a side on a side, or the middle on the middle.
    func move(_ places: (CGRect) -> [CGFloat]) -> CGFloat? {
        let own = places(frame)
        var best: CGFloat?
        for other in others {
            let wanted = places(other)
            for (mine, its) in [(0, 0), (0, 2), (1, 1), (2, 0), (2, 2)] {
                let distance = wanted[its] - own[mine]
                if abs(distance) <= reach, abs(distance) < abs(best ?? .infinity) { best = distance }
            }
        }
        return best
    }
    func meets(_ place: CGFloat, _ own: [CGFloat], at index: Int) -> Bool {
        (index == 1 ? [own[1]] : [own[0], own[2]]).contains { abs($0 - place) < 0.01 }
    }
    let (x, y) = (move(columns), move(rows))
    let moved = frame.offsetBy(dx: x ?? 0, dy: y ?? 0)
    var lines: [(CGPoint, CGPoint)] = []
    for other in others {
        let both = moved.union(other)
        if x != nil {
            for (index, place) in columns(other).enumerated() where meets(place, columns(moved), at: index) {
                lines.append((CGPoint(x: place, y: both.minY), CGPoint(x: place, y: both.maxY)))
            }
        }
        if y != nil {
            for (index, place) in rows(other).enumerated() where meets(place, rows(moved), at: index) {
                lines.append((CGPoint(x: both.minX, y: place), CGPoint(x: both.maxX, y: place)))
            }
        }
    }
    return (CGPoint(x: x ?? 0, y: y ?? 0), lines)
}
