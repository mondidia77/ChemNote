import UIKit

/// The pages of an imported PDF, stacked from top to bottom and scaled to the width of a note.
final class PDFPages {
    let size: CGSize
    private let pages: [(page: CGPDFPage, size: CGSize, frame: CGRect)]

    var frames: [CGRect] { pages.map { $0.frame } }

    /// `order` holds the page of the file for each position, counted from 0.
    /// Nil when the file is not a readable PDF or needs a password.
    init?(url: URL, order: [Int]? = nil) {
        guard let document = CGPDFDocument(url as CFURL), document.isUnlocked,
              document.numberOfPages > 0 else { return nil }
        var pages: [(page: CGPDFPage, size: CGSize, frame: CGRect)] = []
        var top: CGFloat = 0
        for index in order ?? Array(0..<document.numberOfPages) {
            guard let page = document.page(at: index + 1) else { return nil }
            var size = page.getBoxRect(.cropBox).size
            if page.rotationAngle % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
            guard size.width > 0, size.height > 0 else { return nil }
            let height = notePageSize.width / size.width * size.height
            pages.append((page, size, CGRect(x: 0, y: top, width: notePageSize.width, height: height)))
            top += height + Paper.gap
        }
        self.pages = pages
        size = CGSize(width: notePageSize.width, height: top - Paper.gap)
    }

    func draw(_ rect: CGRect, in context: CGContext) {
        for (page, size, frame) in pages where frame.intersects(rect) {
            context.saveGState()
            context.clip(to: frame)
            context.setFillColor(UIColor.white.cgColor)
            context.fill(frame)
            // PDF coordinates start at the bottom left.
            context.translateBy(x: 0, y: frame.maxY)
            context.scaleBy(x: frame.width / size.width, y: -frame.height / size.height)
            context.concatenate(page.getDrawingTransform(
                .cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
            context.restoreGState()
        }
    }
}

/// Draws only the visible part of the paper or PDF, again at a higher resolution after zooming in.
final class PageBackground: UIView {
    private final class Tiles: CATiledLayer {
        override class func fadeDuration() -> CFTimeInterval { 0 }
    }

    override class var layerClass: AnyClass { Tiles.self }

    /// Called on background threads.
    private let content: (CGRect, CGContext) -> Void

    init(size: CGSize, content: @escaping (CGRect, CGContext) -> Void) {
        self.content = content
        super.init(frame: CGRect(origin: .zero, size: size))
        isUserInteractionEnabled = false
        isOpaque = false
        let tiles = layer as! CATiledLayer
        tiles.tileSize = CGSize(width: 1024, height: 1024)
        tiles.levelsOfDetail = 4
        tiles.levelsOfDetailBias = 3
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        content(rect, context)
    }
}
