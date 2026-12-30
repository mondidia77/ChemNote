import UIKit

/// What is printed on the pages of a note.
enum Paper: String, Codable, CaseIterable {
    case plain, lined, grid, dotted

    /// A4 at the width of a note.
    static let pageHeight: CGFloat = 1980
    static let gap: CGFloat = 16

    var name: String {
        switch self {
        case .plain: "백지"
        case .lined: "줄 노트"
        case .grid: "모눈"
        case .dotted: "점"
        }
    }

    /// Draws the part of the pages inside `rect`. A single page can have any height.
    func draw(_ rect: CGRect, in context: CGContext, size: CGSize, pageCount: Int) {
        let height = pageCount == 1 ? size.height : Self.pageHeight
        for index in 0..<pageCount {
            let page = CGRect(x: 0, y: CGFloat(index) * (height + Self.gap), width: size.width, height: height)
            let part = page.intersection(rect)
            guard !part.isEmpty else { continue }
            context.setFillColor(UIColor.white.cgColor)
            context.fill(part)
            let color = UIColor(red: 0.62, green: 0.7, blue: 0.82, alpha: 1).cgColor
            context.setFillColor(color)
            let step: CGFloat = self == .lined ? 48 : 40
            let rows = stride(from: page.minY + (self == .lined ? 144 : step), to: page.maxY - 1, by: step)
            let columns = stride(from: page.minX + step, to: page.maxX - 1, by: step)
            if self == .lined || self == .grid {
                for y in rows { context.fill(CGRect(x: part.minX, y: y, width: part.width, height: 1).intersection(part)) }
            }
            if self == .grid {
                for x in columns { context.fill(CGRect(x: x, y: part.minY, width: 1, height: part.height).intersection(part)) }
            }
            if self == .dotted {
                for y in rows where y > part.minY - 3 && y < part.maxY + 3 {
                    for x in columns where x > part.minX - 3 && x < part.maxX + 3 {
                        context.fillEllipse(in: CGRect(x: x - 2, y: y - 2, width: 4, height: 4))
                    }
                }
            }
        }
    }
}
