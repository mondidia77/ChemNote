import PDFKit

extension String {
    /// The same for H₂O and h2o, whatever the case, the spaces and the kind of digits.
    var searchKey: String {
        precomposedStringWithCompatibilityMapping.lowercased().filter { !$0.isWhitespace }
    }
}

/// The pages of an imported PDF, stacked from top to bottom and scaled to the width of a note.
final class PDFPages {
    let size: CGSize
    private let url: URL
    private let order: [Int]?
    /// Only for its text. Used from the main thread, while the pages are drawn on others.
    private lazy var document = PDFDocument(url: url)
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
        self.url = url
        self.order = order
        size = CGSize(width: notePageSize.width, height: top - Paper.gap)
    }

    /// The text between two points and the area of each of its lines, or nil where the PDF has no text.
    // shortcut: ends at the edge of the page it starts on, join the pages when longer quotes are needed
    func text(from start: CGPoint, to end: CGPoint) -> (text: String, lines: [CGRect])? {
        guard let position = pages.firstIndex(where: { $0.frame.contains(start) }),
              let page = document?.page(at: order?[position] ?? position) else { return nil }
        let frame = pages[position].frame
        let toNote = transform(at: position)
        let toPDF = toNote.inverted()
        let end = CGPoint(x: min(max(end.x, frame.minX), frame.maxX), y: min(max(end.y, frame.minY), frame.maxY))
        guard let selection = page.selection(from: start.applying(toPDF), to: end.applying(toPDF)),
              let text = selection.string, !text.allSatisfy(\.isWhitespace) else { return nil }
        return (text, selection.selectionsByLine().map { $0.bounds(for: page).applying(toNote) })
    }

    /// From the coordinates of a page to those of the note, with the same steps as in `draw`.
    private func transform(at position: Int) -> CGAffineTransform {
        let (source, size, frame) = pages[position]
        return source
            .getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true)
            .concatenating(CGAffineTransform(
                a: frame.width / size.width, b: 0, c: 0, d: -frame.height / size.height, tx: frame.minX, ty: frame.maxY))
    }

    /// The lines that contain the words.
    func find(_ words: String) -> [CGRect] {
        let key = words.searchKey
        return pages.indices.flatMap { position -> [CGRect] in
            guard let page = document?.page(at: order?[position] ?? position), page.string?.searchKey.contains(key) == true,
                  let all = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters)) else { return [] }
            let toNote = transform(at: position)
            return all.selectionsByLine()
                .filter { $0.string?.searchKey.contains(key) == true }
                .map { $0.bounds(for: page).applying(toNote) }
        }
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
