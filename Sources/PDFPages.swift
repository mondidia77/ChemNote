import PDFKit
import Vision

extension String {
    /// The same for H₂O and h2o, whatever the case, the spaces and the kind of digits.
    var searchKey: String {
        precomposedStringWithCompatibilityMapping.lowercased().filter { !$0.isWhitespace }
    }
}

/// Reads printed or written text on the device, nothing is sent anywhere. Slow, so not for the main thread.
func recognizeLines(in image: CGImage, asSentences: Bool = false) throws -> [VNRecognizedTextObservation] {
    let request = VNRecognizeTextRequest()
    request.recognitionLanguages = ["ko-KR", "en-US"]
    // Prefers real words, which would spoil formulas.
    request.usesLanguageCorrection = asSentences
    // The default leaves out small writing on a full page.
    request.minimumTextHeight = 0.005
    try VNImageRequestHandler(cgImage: image).perform([request])
    return request.results ?? []
}

/// A word read from the picture of a page. Its frame is a part of the page, from 0 to 1.
struct PDFWord: Codable {
    var text: String
    var line: Int
    var frame: CGRect
}

/// The pages of an imported PDF, stacked from top to bottom and scaled to the width of a note.
final class PDFPages {
    let size: CGSize
    private let url: URL
    private let order: [Int]?
    private let styles: [PageStyle?]
    /// Only for its text. Used from the main thread, while the pages are drawn on others.
    private lazy var document = PDFDocument(url: url)
    /// The words read from the pictures of pages, by position. Used from the main thread only.
    var words: [Int: [PDFWord]] = [:]
    private var kinds: [Int: TextKind] = [:]
    /// Without a page of the file it is an empty one.
    private let pages: [(page: CGPDFPage?, size: CGSize, frame: CGRect)]

    var frames: [CGRect] { pages.map { $0.frame } }

    private static let knownFrames = NSCache<NSString, NSArray>()

    /// The same as `frames`, but opens the file only once for each order. The PDF of a note never changes.
    static func frames(of url: URL, order: [Int]?) -> [CGRect]? {
        let key = "\(url.lastPathComponent) \(order ?? [])" as NSString
        if let known = knownFrames.object(forKey: key) as? [CGRect] { return known }
        guard let frames = PDFPages(url: url, order: order)?.frames else { return nil }
        knownFrames.setObject(frames as NSArray, forKey: key)
        return frames
    }

    /// `order` holds the page of the file for each position, counted from 0, or a number below 0 as in `Note.pdfOrder`.
    /// Nil when the file is not a readable PDF or needs a password.
    init?(url: URL, order: [Int]? = nil, styles: [PageStyle?]? = nil) {
        guard let document = CGPDFDocument(url as CFURL), document.isUnlocked,
              document.numberOfPages > 0 else { return nil }
        var pages: [(page: CGPDFPage?, size: CGSize, frame: CGRect)] = []
        var top: CGFloat = 0
        for index in order ?? Array(0..<document.numberOfPages) {
            guard let page = document.page(at: (index < 0 ? ~index : index) + 1) else { return nil }
            var size = page.getBoxRect(.cropBox).size
            if page.rotationAngle % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
            guard size.width > 0, size.height > 0 else { return nil }
            let height = notePageSize.width / size.width * size.height
            pages.append((index < 0 ? nil : page, size, CGRect(x: 0, y: top, width: notePageSize.width, height: height)))
            top += height + Paper.gap
        }
        self.pages = pages
        self.url = url
        self.order = order
        self.styles = styles ?? []
        size = CGSize(width: notePageSize.width, height: top - Paper.gap)
    }

    private enum TextKind {
        /// The text in the file is all there is.
        case complete
        /// Little or none, as in a scan. The page can show more than that.
        case sparse
        /// Letters without a meaning, because the file does not tell what its fonts show.
        case garbled
    }

    private func pdfPage(at position: Int) -> PDFPage? {
        pages[position].page == nil ? nil : document?.page(at: order?[position] ?? position)
    }

    /// The size of a page in the coordinates of its PDF.
    func size(at position: Int) -> CGSize { pages[position].size }

    private func kind(at position: Int) -> TextKind {
        if let kind = kinds[position] { return kind }
        // There is nothing to read on an empty page.
        if pages[position].page == nil { return .complete }
        let letters = (pdfPage(at: position)?.string ?? "").unicodeScalars.filter { !$0.properties.isWhitespace }
        let unknown = letters.filter {
            $0 == "\u{FFFD}" || [.privateUse, .unassigned, .control].contains($0.properties.generalCategory)
        }
        let kind: TextKind = unknown.count * 5 > letters.count ? .garbled : letters.count < 50 ? .sparse : .complete
        kinds[position] = kind
        return kind
    }

    /// The first page in the area whose picture must be read before all of its text can be selected.
    func unread(in area: CGRect) -> Int? {
        pages.indices.first { pages[$0].frame.intersects(area) && words[$0] == nil && kind(at: $0) != .complete }
    }

    /// Whether there is text at the point, or could be because the page was not read yet.
    func hasText(at point: CGPoint) -> Bool {
        guard let position = pages.firstIndex(where: { $0.frame.contains(point) }) else { return false }
        if unread(in: CGRect(origin: point, size: CGSize(width: 1, height: 1))) != nil { return true }
        let toNote = transform(at: position)
        if kind(at: position) != .garbled, let page = pdfPage(at: position),
           let word = page.selectionForWord(at: point.applying(toNote.inverted())),
           word.bounds(for: page).applying(toNote).insetBy(dx: -10, dy: -10).contains(point) { return true }
        return words[position]?.contains { inNote($0.frame, at: position).insetBy(dx: -10, dy: -10).contains(point) } == true
    }

    private func inNote(_ part: CGRect, at position: Int) -> CGRect {
        let frame = pages[position].frame
        return CGRect(
            x: frame.minX + part.minX * frame.width, y: frame.minY + part.minY * frame.height,
            width: part.width * frame.width, height: part.height * frame.height)
    }

    static func wordsURL(for pdf: URL) -> URL {
        .cachesDirectory.appending(path: pdf.deletingPathExtension().lastPathComponent + ".words")
    }

    /// Reads the picture of a page, or takes the words from the last time. Slow, so not for the main thread.
    func readWords(at position: Int) throws -> [PDFWord] {
        let file = Self.wordsURL(for: url)
        func stored() -> [Int: [PDFWord]] {
            (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Int: [PDFWord]].self, from: $0) } ?? [:]
        }
        let number = order?[position] ?? position
        if let words = stored()[number] { return words }

        let frame = pages[position].frame
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(2, 4000 / max(frame.width, frame.height))
        format.opaque = true
        let picture = UIGraphicsImageRenderer(size: frame.size, format: format).image { context in
            context.cgContext.translateBy(x: 0, y: -frame.minY)
            draw(frame, in: context.cgContext)
        }
        guard let image = picture.cgImage else { return [] }
        let words = try recognizeLines(in: image).enumerated().flatMap { line, found -> [PDFWord] in
            guard let guess = found.topCandidates(1).first else { return [] }
            return guess.string.split(separator: " ").map { word in
                // Vision counts from the bottom.
                let box = (try? guess.boundingBox(for: word.startIndex..<word.endIndex))?.boundingBox ?? found.boundingBox
                return PDFWord(
                    text: String(word), line: line,
                    frame: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height))
            }
        }
        // Again from the file, another page may have been added meanwhile. Only saves time.
        try? JSONEncoder().encode(stored().merging([number: words]) { $1 }).write(to: file, options: .atomic)
        return words
    }

    /// The words from one point to another as they are read, line by line.
    // shortcut: takes columns side by side as one line, group the lines into blocks if that gets in the way
    private func readText(at position: Int, from start: CGPoint, to end: CGPoint) -> (text: String, lines: [CGRect])? {
        let lines = Dictionary(grouping: words[position] ?? [], by: \.line).sorted { $0.key < $1.key }.map { _, words in
            words.map { (text: $0.text, frame: inNote($0.frame, at: position)) }
        }
        let frames = lines.map { $0.reduce(CGRect.null) { $0.union($1.frame) } }
        let isOneLine = frames.contains { ($0.minY...$0.maxY).contains(start.y) && ($0.minY...$0.maxY).contains(end.y) }
        let isBackwards = isOneLine ? end.x < start.x : end.y < start.y
        let (first, last) = isBackwards ? (end, start) : (start, end)
        var (texts, areas): ([String], [CGRect]) = ([], [])
        for (line, frame) in zip(lines, frames) where frame.maxY > first.y && frame.minY < last.y {
            let picked = line.filter {
                (isOneLine || frame.minY <= first.y ? $0.frame.maxX > first.x : true)
                    && (isOneLine || frame.maxY >= last.y ? $0.frame.minX < last.x : true)
            }
            guard !picked.isEmpty else { continue }
            texts.append(picked.map(\.text).joined(separator: " "))
            areas.append(picked.reduce(CGRect.null) { $0.union($1.frame) })
        }
        return texts.isEmpty ? nil : (texts.joined(separator: "\n"), areas)
    }

    /// The text between two points and the area of each of its lines, or nil where there is none or it was not read yet.
    // shortcut: ends at the edge of the page it starts on, join the pages when longer quotes are needed
    func text(from start: CGPoint, to end: CGPoint) -> (text: String, lines: [CGRect])? {
        guard let position = pages.firstIndex(where: { $0.frame.contains(start) }),
              let page = pdfPage(at: position) else { return nil }
        let frame = pages[position].frame
        let toNote = transform(at: position)
        let toPDF = toNote.inverted()
        let end = CGPoint(x: min(max(end.x, frame.minX), frame.maxX), y: min(max(end.y, frame.minY), frame.maxY))
        guard kind(at: position) != .garbled,
              let selection = page.selection(from: start.applying(toPDF), to: end.applying(toPDF)),
              let text = selection.string, !text.allSatisfy(\.isWhitespace) else {
            return readText(at: position, from: start, to: end)
        }
        return (text, selection.selectionsByLine().map { $0.bounds(for: page).applying(toNote) })
    }

    /// From the coordinates of a page to those of the note, with the same steps as in `draw`.
    func transform(at position: Int) -> CGAffineTransform {
        let (source, size, frame) = pages[position]
        let fit = source?.getDrawingTransform(
            .cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true)
        return (fit ?? .identity)
            .concatenating(CGAffineTransform(
                a: frame.width / size.width, b: 0, c: 0, d: -frame.height / size.height, tx: frame.minX, ty: frame.maxY))
    }

    /// The lines that contain the words. Slow for scans that were not read yet.
    func find(_ words: String) throws -> [CGRect] {
        let key = words.searchKey
        return try pages.indices.flatMap { position -> [CGRect] in
            try Task.checkCancellation()
            guard let page = pdfPage(at: position), page.string?.searchKey.contains(key) == true,
                  let all = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters)) else {
                guard kind(at: position) != .complete else { return [] }
                return try Dictionary(grouping: readWords(at: position), by: \.line).values
                    .filter { $0.map(\.text).joined().searchKey.contains(key) }
                    .map { inNote($0.reduce(CGRect.null) { $0.union($1.frame) }, at: position) }
            }
            let toNote = transform(at: position)
            return all.selectionsByLine()
                .filter { $0.string?.searchKey.contains(key) == true }
                .map { $0.bounds(for: page).applying(toNote) }
        }
    }

    func draw(_ rect: CGRect, in context: CGContext) {
        for (position, (page, size, frame)) in pages.enumerated() where frame.intersects(rect) {
            context.saveGState()
            context.clip(to: frame)
            context.setFillColor(UIColor.white.cgColor)
            context.fill(frame)
            defer { context.restoreGState() }
            guard let page else {
                let style = styles.indices.contains(position) ? styles[position] ?? PageStyle() : PageStyle()
                context.translateBy(x: 0, y: frame.minY)
                style.paper.draw(
                    frame.intersection(rect).offsetBy(dx: 0, dy: -frame.minY), in: context, size: frame.size, pageCount: 1, color: style.color)
                continue
            }
            // PDF coordinates start at the bottom left.
            context.translateBy(x: 0, y: frame.maxY)
            context.scaleBy(x: frame.width / size.width, y: -frame.height / size.height)
            context.concatenate(page.getDrawingTransform(
                .cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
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
