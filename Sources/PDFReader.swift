import PDFKit
import PencilKit
import SwiftUI

/// The document behind a note, whose pages also show what was written on them.
final class ReaderContent: NSObject, PDFDocumentDelegate {
    let document: PDFDocument
    let pages: PDFPages
    private let note: Note
    private let marks: [CGRect]
    private let currentMark: Int
    private let frames: [CGRect]

    /// Nil when the PDF of the note cannot be read.
    init?(note: Note, marks: [CGRect] = [], currentMark: Int = 0) {
        guard let file = try? (note.pdfSize == nil ? note.paperPDF() : note.pdfURL),
              let pages = PDFPages(url: file, order: note.pdfOrder), let document = PDFDocument(url: file) else { return nil }
        self.document = document
        self.pages = pages
        self.note = note
        self.marks = marks
        self.currentMark = currentMark
        frames = pages.frames
        super.init()
        // Before any page is asked for, because it decides their class.
        document.delegate = self
        var order = Array(0..<document.pageCount)
        let wanted = note.pdfOrder ?? order
        let kept = wanted.filter { $0 >= 0 }
        for (position, number) in kept.enumerated() {
            guard let now = order.firstIndex(of: number), now != position else { continue }
            document.exchangePage(at: position, withPageAt: now)
            order.swapAt(position, now)
        }
        // The deleted pages are behind the others now.
        for position in (kept.count..<order.count).reversed() { document.removePage(at: position) }
        for (position, number) in wanted.enumerated() where number < 0 {
            let empty = InkedPage()
            empty.setBounds(CGRect(origin: .zero, size: pages.size(at: position)), for: .mediaBox)
            document.insert(empty, at: position)
        }
    }

    func classForPage() -> AnyClass { InkedPage.self }

    /// Whether the pages would look different with these values.
    func isOutdated(for new: Note, marks: [CGRect], currentMark: Int) -> Bool {
        var old = note
        (old.title, old.folder) = (new.title, new.folder)
        return old != new || self.marks != marks || self.currentMark != currentMark
    }

    /// The topmost tape at a point of the note.
    func tape(at point: CGPoint) -> Tape? { note.tapes?.last { $0.frame.contains(point) } }

    /// The topmost card at a point of the note, when it is folded.
    func foldedCard(at point: CGPoint) -> Card? {
        note.cards?.last { $0.shown.contains(point) }.flatMap { $0.isFolded ? $0 : nil }
    }

    /// Draws the writing over a page of this size, whose bottom left corner is at the origin. Called on background threads.
    fileprivate func draw(_ position: Int, size: CGSize, in context: CGContext) {
        guard frames.indices.contains(position) else { return }
        let frame = frames[position]
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: size.width / frame.width, y: -size.height / frame.height)
        context.translateBy(x: -frame.minX, y: -frame.minY)
        context.clip(to: frame)
        // Only the part that is asked for, but as sharp as the screen shows it.
        let area = context.boundingBoxOfClipPath.integral
        guard !area.isEmpty else { return }
        let transform = context.ctm
        let pixels = sqrt(abs(transform.a * transform.d - transform.b * transform.c))
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        note.drawWriting(area, in: context, inkScale: min(max(pixels, 0.2), 4000 / max(area.width, area.height)))
        context.setStrokeColor(Tape.edgeColor.cgColor)
        context.setLineWidth(1.5)
        context.setLineDash(phase: 0, lengths: [6, 4])
        for tape in note.tapes ?? [] where !tape.isHiding { context.stroke(tape.frame) }
        for (index, place) in marks.enumerated() where place.intersects(area) {
            let color: UIColor = index == currentMark ? .systemOrange : .systemYellow
            context.setFillColor(color.withAlphaComponent(0.35).cgColor)
            context.fill(place.insetBy(dx: -4, dy: -4))
        }
    }
}

final class InkedPage: PDFPage {
    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        super.draw(with: box, to: context)
        guard let document, let content = document.delegate as? ReaderContent else { return }
        var size = bounds(for: box).size
        if rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
        content.draw(document.index(for: self), size: size, in: context)
    }
}

struct OutlineEntry: Identifiable {
    let id: Int
    let title: String
    let level: Int
    /// The page of the file, counted from 0.
    let page: Int
}

/// The table of contents that some PDFs have.
func outline(of file: URL) -> [OutlineEntry] {
    guard let document = PDFDocument(url: file), let root = document.outlineRoot else { return [] }
    var entries: [OutlineEntry] = []
    func add(_ item: PDFOutline, level: Int) {
        for index in 0..<item.numberOfChildren {
            guard let child = item.child(at: index) else { continue }
            // An entry names its page directly or with an action.
            let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
            if let title = child.label, let page = destination?.page {
                entries.append(OutlineEntry(id: entries.count, title: title, level: level, page: document.index(for: page)))
            }
            add(child, level: level + 1)
        }
    }
    add(root, level: 0)
    return entries
}

/// Tells when it has a size, which its position and zoom depend on.
final class ReaderView: PDFView {
    var onFirstLayout: () -> Void = {}
    private var hasSize = false

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        let fit = scaleFactorForSizeToFit
        if fit > 0, abs(minScaleFactor - fit) > 0.0001 {
            minScaleFactor = fit
            maxScaleFactor = fit * 5
        }
        guard !hasSize else { return }
        hasSize = true
        DispatchQueue.main.async { self.onFirstLayout() }
    }
}

/// The system's PDF viewer: scrolls, zooms, selects text, follows links. Takes over the place shown
/// on the canvas when it appears, and gives it back when it goes.
struct PDFReader: UIViewRepresentable {
    let note: Note
    let marks: [CGRect]
    let currentMark: Int
    let ref: CanvasRef
    /// Whether the pages are turned to the side instead of scrolled.
    let flips: Bool
    /// Adds a page before the first (true) or after the last one. Nil when the note cannot have more.
    let onAddPage: ((Bool) -> Void)?
    /// Gets the visible page, counted from 0, and the number of pages.
    let onPage: (Int, Int) -> Void
    let onTape: (Tape) -> Void
    /// A folded sticky note was touched.
    let onFolded: (Card) -> Void
    /// The Pencil touched the page, which is a wish to write.
    let onPencil: () -> Void

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.displayMode = flips ? .singlePage : .singlePageContinuous
        if flips {
            view.displayDirection = .horizontal
            view.usePageViewController(true, withViewOptions: [UIPageViewController.OptionsKey.interPageSpacing: 20])
        }
        view.displaysPageBreaks = true
        view.pageBreakMargins = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        view.backgroundColor = .systemGray5
        view.autoScales = true
        view.accessibilityIdentifier = "reader"
        let coordinator = context.coordinator
        coordinator.start(with: view)
        view.onFirstLayout = { [weak coordinator] in coordinator?.followCanvas() }
        ref.reader = coordinator
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        // A new document makes SwiftUI update again, which never ends while it is still updating.
        DispatchQueue.main.async { [weak coordinator] in
            guard let coordinator, coordinator.parent.ref.reader === coordinator else { return }
            coordinator.reload()
        }
    }

    static func dismantleUIView(_ view: ReaderView, coordinator: Coordinator) {
        coordinator.moveCanvas()
        if coordinator.parent.ref.reader === coordinator { coordinator.parent.ref.reader = nil }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PDFReader
        private weak var view: ReaderView?
        private var content: ReaderContent?
        /// The page to show once the pages have changed.
        var wantedPage: Int?
        /// Follows a finger that pulls the first or last page further.
        private let pull = UIPanGestureRecognizer()
        private var pullsPastStart = false
        private var pullsPastEnd = false
        private let pullHint = PullHint()

        init(parent: PDFReader) {
            self.parent = parent
        }

        func start(with view: ReaderView) {
            self.view = view
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tap.delegate = self
            view.addGestureRecognizer(tap)
            pull.addTarget(self, action: #selector(pulled))
            pull.delegate = self
            view.addGestureRecognizer(pull)
            view.addSubview(pullHint)
            NotificationCenter.default.addObserver(self, selector: #selector(pageChanged), name: .PDFViewPageChanged, object: view)
            show()
        }

        private func show() {
            content = ReaderContent(note: parent.note, marks: parent.marks, currentMark: parent.currentMark)
            view?.document = content?.document
        }

        /// Shows changes of the note at the same place.
        func reload() {
            guard let content, content.isOutdated(for: parent.note, marks: parent.marks, currentMark: parent.currentMark) else { return }
            if let wantedPage {
                self.wantedPage = nil
                show()
                guard let page = self.content?.document.page(at: wantedPage) else { return }
                view?.layoutIfNeeded()
                view?.go(to: page)
                pageChanged()
            } else {
                moveCanvas()
                show()
                followCanvas()
            }
        }

        /// Whether the start of the first page or the end of the last one is on the screen and nothing is being selected.
        private func isAtEdge(start: Bool) -> Bool {
            guard let view, let document = content?.document, let page = document.page(at: start ? 0 : document.pageCount - 1),
                  view.currentSelection == nil else { return false }
            if parent.flips { return view.currentPage == page && view.scaleFactor < view.scaleFactorForSizeToFit * 1.02 }
            let frame = view.convert(page.bounds(for: .cropBox), from: page)
            return start ? frame.minY > view.bounds.minY - 20 : frame.maxY < view.bounds.maxY + 20
        }

        @objc private func pulled() {
            guard let view, let onAddPage = parent.onAddPage else { return }
            if pull.state == .began { (pullsPastStart, pullsPastEnd) = (isAtEdge(start: true), isAtEdge(start: false)) }
            let moved = pull.translation(in: view)
            let distance = -(parent.flips ? moved.x : moved.y)
            let part = (distance < 0 ? pullsPastStart : pullsPastEnd) ? abs(distance) / 260 : 0
            let isPulling = pull.state == .began || pull.state == .changed
            let adds = pull.state == .ended && pullHint.isFull
            pullHint.show(isPulling ? part : 0, start: distance < 0, flips: parent.flips, in: view.bounds)
            guard adds else { return }
            // A new document stops the pages where they are, so first let them spring back.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { onAddPage(distance < 0) }
        }

        /// Goes to the part of the note that the canvas shows.
        func followCanvas() {
            guard let view, let content, let canvas = parent.ref.view, view.bounds.width > 0, canvas.bounds.width > 0 else { return }
            view.layoutIfNeeded()
            // Compared with a page that fills the width.
            let zoom = canvas.zoomScale * notePageSize.width / canvas.bounds.width
            if zoom < 1.01 {
                view.autoScales = true
            } else {
                view.autoScales = false
                view.scaleFactor = view.scaleFactorForSizeToFit * zoom
            }
            view.layoutDocumentView()
            var point = CGPoint(x: canvas.contentOffset.x / canvas.zoomScale, y: canvas.contentOffset.y / canvas.zoomScale)
            let frames = content.pages.frames
            // The canvas rounds its offset, so the top of a page can seem to be on the page before.
            let position = parent.flips ? canvas.visiblePage : frames.lastIndex { $0.minY <= point.y + 1 } ?? 0
            guard frames.indices.contains(position), let page = content.document.page(at: position) else { return }
            point.y = min(max(point.y, frames[position].minY), frames[position].maxY - 1)
            view.go(to: PDFDestination(page: page, at: point.applying(content.pages.transform(at: position).inverted())))
            pageChanged()
        }

        /// Brings the canvas to the part of the note that is shown here.
        func moveCanvas() {
            guard let view, view.bounds.width > 0, view.scaleFactorForSizeToFit > 0, let canvas = parent.ref.view,
                  let corner = notePoint(at: CGPoint(x: 1, y: 1)) else { return }
            let zoom = view.scaleFactor / view.scaleFactorForSizeToFit
            canvas.show(corner, zoom: zoom * canvas.bounds.width / notePageSize.width)
        }

        private func notePoint(at point: CGPoint) -> CGPoint? {
            guard let view, let content,
                  let page = parent.flips ? view.currentPage : view.page(for: point, nearest: true) else { return nil }
            let position = content.document.index(for: page)
            guard content.pages.frames.indices.contains(position) else { return nil }
            var place = view.convert(point, to: page).applying(content.pages.transform(at: position))
            // The margin above a page would belong to the page before it.
            place.y = max(place.y, content.pages.frames[position].minY)
            return place
        }

        @objc private func pageChanged() {
            guard let content, let page = view?.currentPage else { return }
            let (position, count) = (content.document.index(for: page), content.document.pageCount)
            let onPage = parent.onPage
            // Can come while SwiftUI is updating this view.
            DispatchQueue.main.async { onPage(position, count) }
        }

        private func tape(at point: CGPoint) -> Tape? { notePoint(at: point).flatMap { content?.tape(at: $0) } }

        private func foldedCard(at point: CGPoint) -> Card? { notePoint(at: point).flatMap { content?.foldedCard(at: $0) } }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if touch.type == .pencil {
                let onPencil = parent.onPencil
                DispatchQueue.main.async { onPencil() }
                return false
            }
            if gesture == pull { return true }
            let point = touch.location(in: view)
            return tape(at: point) != nil || foldedCard(at: point) != nil
        }

        func gestureRecognizer(
            _ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }

        @objc private func tapped(_ gesture: UITapGestureRecognizer) {
            let point = gesture.location(in: view)
            if let tape = tape(at: point) { parent.onTape(tape) } else if let card = foldedCard(at: point) { parent.onFolded(card) }
        }
    }
}
