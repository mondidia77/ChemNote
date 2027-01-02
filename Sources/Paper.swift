import UIKit

/// How an empty page looks.
struct PageStyle: Codable, Equatable {
    var paper = Paper.plain
    var color = Paper.white
}

/// Whether something lies in one of these parts of a note.
func lies(_ place: CGRect, in areas: [CGRect]) -> Bool {
    areas.contains { $0.minY <= place.midY && place.midY < $0.maxY }
}

/// What is printed on the pages of a note.
enum Paper: String, Codable, CaseIterable {
    case plain, lined, narrow, grid, graph, dotted, hexagon, isometric, cornell, checklist, planner, manuscript, music

    /// A4 at the width of a note.
    static let pageHeight: CGFloat = 1980
    static let gap: CGFloat = 16

    static let white = 0xFFFFFF
    static let colors: [(name: String, color: Int)] = [("흰색", white), ("미색", 0xF7F0DC), ("검은색", 0x1C1C1E)]

    /// Whether writing on this color has to be light.
    static func isDark(_ color: Int) -> Bool {
        299 * (color >> 16 & 0xFF) + 587 * (color >> 8 & 0xFF) + 114 * (color & 0xFF) < 128_000
    }

    var name: String {
        switch self {
        case .plain: "백지"
        case .lined: "줄 노트"
        case .narrow: "좁은 줄"
        case .grid: "모눈"
        case .graph: "그래프 용지"
        case .dotted: "점"
        case .hexagon: "육각형 모눈"
        case .isometric: "삼각형 모눈"
        case .cornell: "코넬 노트"
        case .checklist: "할 일 목록"
        case .planner: "주간 계획"
        case .manuscript: "원고지"
        case .music: "오선지"
        }
    }

    /// Draws the part of the pages inside `rect`. A single page can have any height. Small pictures need thicker lines.
    func draw(_ rect: CGRect, in context: CGContext, size: CGSize, pageCount: Int, color: Int = Paper.white, line: CGFloat = 1) {
        let height = pageCount == 1 ? size.height : Self.pageHeight
        let parts = [color >> 16, color >> 8, color].map { CGFloat($0 & 0xFF) / 255 }
        /// The color of the paper mixed with that of the lines.
        func tint(_ amount: CGFloat) -> CGColor {
            let ink: [CGFloat] = Self.isDark(color) ? [0.8, 0.87, 1] : [0.24, 0.4, 0.64]
            let mixed = zip(parts, ink).map { $0 + ($1 - $0) * amount }
            return UIColor(red: mixed[0], green: mixed[1], blue: mixed[2], alpha: 1).cgColor
        }
        for index in 0..<pageCount {
            let page = CGRect(x: 0, y: CGFloat(index) * (height + Self.gap), width: size.width, height: height)
            let part = page.intersection(rect)
            guard !part.isEmpty else { continue }
            context.saveGState()
            context.clip(to: part)
            context.setFillColor(tint(0))
            context.fill(part)
            context.translateBy(x: page.minX, y: page.minY)
            print(part.offsetBy(dx: -page.minX, dy: -page.minY), of: page.size, in: context, line: line, tint: tint)
            context.restoreGState()
        }
    }

    /// Draws the lines of one page, whose corner is at the origin.
    private func print(_ part: CGRect, of page: CGSize, in context: CGContext, line: CGFloat, tint: (CGFloat) -> CGColor) {
        let (width, height) = (page.width, page.height)
        let (normal, strong) = (tint(Self.lineTint), tint(0.85))
        func fill(_ rect: CGRect, _ color: CGColor?) {
            guard rect.intersects(part) else { return }
            context.setFillColor(color ?? normal)
            context.fill(rect)
        }
        func across(_ y: CGFloat, from: CGFloat = 0, to: CGFloat? = nil, _ color: CGColor? = nil) {
            fill(CGRect(x: from, y: y, width: (to ?? width) - from, height: line), color)
        }
        func down(_ x: CGFloat, from: CGFloat = 0, to: CGFloat? = nil, _ color: CGColor? = nil) {
            fill(CGRect(x: x, y: from, width: line, height: (to ?? height) - from), color)
        }
        func lines(from first: CGFloat, by step: CGFloat) -> StrideTo<CGFloat> { stride(from: first, to: height - 1, by: step) }
        func stroke(_ path: CGPath) {
            context.setStrokeColor(normal)
            context.setLineWidth(line)
            context.addPath(path)
            context.strokePath()
        }

        switch self {
        case .plain: break
        case .lined: for y in lines(from: 144, by: 48) { across(y) }
        case .narrow: for y in lines(from: 108, by: 36) { across(y) }
        case .grid:
            for y in lines(from: 40, by: 40) { across(y) }
            for x in stride(from: 40, to: width - 1, by: 40) { down(x) }
        case .graph:
            // The thick lines last, or the others would cut them.
            for isThick in [false, true] {
                let color = isThick ? strong : tint(0.3)
                for (index, y) in lines(from: 20, by: 20).enumerated() where (index % 5 == 4) == isThick { across(y, color) }
                for (index, x) in stride(from: 20, to: width - 1, by: 20).enumerated() where (index % 5 == 4) == isThick { down(x, color) }
            }
        case .dotted:
            let radius = max(2, line)
            context.setFillColor(normal)
            for y in lines(from: 40, by: 40) where y > part.minY - 9 && y < part.maxY + 9 {
                for x in stride(from: 40, to: width - 1, by: 40) where x > part.minX - 9 && x < part.maxX + 9 {
                    context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
                }
            }
        case .hexagon:
            // Standing on a corner, like the rings of a structure. Each one draws three of its sides, the others belong to its neighbors.
            let side: CGFloat = 44
            let half = side * sqrt(3) / 2
            let path = CGMutablePath()
            for row in 0...Int(height / (1.5 * side)) + 1 {
                let y = CGFloat(row) * 1.5 * side
                guard y > part.minY - 2 * side, y < part.maxY + 2 * side else { continue }
                for column in 0...Int(width / (2 * half)) + 1 {
                    let x = CGFloat(column) * 2 * half + (row % 2 == 0 ? 0 : half)
                    guard x > part.minX - 2 * side, x < part.maxX + 2 * side else { continue }
                    path.move(to: CGPoint(x: x - half, y: y + side / 2))
                    path.addLine(to: CGPoint(x: x - half, y: y - side / 2))
                    path.addLine(to: CGPoint(x: x, y: y - side))
                    path.addLine(to: CGPoint(x: x + half, y: y - side / 2))
                }
            }
            stroke(path)
        case .isometric:
            let side: CGFloat = 56
            for x in stride(from: 0, to: width, by: side * sqrt(3) / 2) { down(x) }
            let path = CGMutablePath()
            let rise = width / sqrt(3)
            for y in stride(from: -(rise / side).rounded(.up) * side, to: height + rise, by: side) {
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: width, y: y + rise))
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: width, y: y - rise))
            }
            stroke(path)
        case .cornell:
            // The title above, the keywords at the left, the summary below.
            let (top, left, bottom) = (CGFloat(168), CGFloat(392), height - 372)
            for y in stride(from: top + 48, to: bottom - 1, by: 48) { across(y, from: left) }
            for y in lines(from: bottom + 48, by: 48) { across(y) }
            across(top, strong)
            across(bottom, strong)
            down(left, from: top, to: bottom, strong)
        case .checklist:
            for y in stride(from: 150, to: height - 80, by: 66) {
                across(y + 42, from: 150, to: width - 80)
                let (left, right, above, below) = (CGFloat(84), CGFloat(118), y + 8, y + 42)
                across(above, from: left, to: right, strong)
                across(below, from: left, to: right + line, strong)
                down(left, from: above, to: below, strong)
                down(right, from: above, to: below, strong)
            }
        case .planner:
            let (edge, top) = (CGFloat(60), CGFloat(150))
            let box = CGSize(width: (width - 2 * edge) / 2, height: (height - top - edge) / 4)
            UIGraphicsPushContext(context)
            for (index, name) in ["월", "화", "수", "목", "금", "토", "일", "메모"].enumerated() {
                let corner = CGPoint(x: edge + CGFloat(index % 2) * box.width, y: top + CGFloat(index / 2) * box.height)
                across(corner.y + 56, from: corner.x, to: corner.x + box.width)
                (name as NSString).draw(
                    at: CGPoint(x: corner.x + 18, y: corner.y + 11),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 28, weight: .semibold), .foregroundColor: UIColor(cgColor: strong)])
            }
            UIGraphicsPopContext()
            for row in 0...4 { across(top + CGFloat(row) * box.height, from: edge, to: width - edge, strong) }
            for column in 0...2 { down(edge + CGFloat(column) * box.width, from: top, to: height - edge, strong) }
        case .manuscript:
            // Twenty letters in a row.
            let (cell, left) = (CGFloat(60), (width - 1200) / 2)
            for y in stride(from: 140, to: height - 80 - cell, by: 84) {
                across(y, from: left, to: left + 20 * cell)
                across(y + cell, from: left, to: left + 20 * cell + line)
                for column in 0...20 { down(left + CGFloat(column) * cell, from: y, to: y + cell) }
            }
        case .music:
            for y in stride(from: 160, to: height - 140, by: 152) {
                for row in 0..<5 { across(y + CGFloat(row) * 16, from: 80, to: width - 80, strong) }
            }
        }
    }

    private static let lineTint: CGFloat = 0.5
}
