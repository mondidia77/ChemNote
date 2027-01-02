import SwiftUI
import PencilKit
import UniformTypeIdentifiers

/// Lets the editor read the scroll position of the live canvas.
final class CanvasRef {
    weak var view: PageCanvas?
    /// Shown instead of the canvas while reading.
    weak var reader: PDFReader.Coordinator?
    /// What the tab of the note showed when another one was chosen.
    private(set) var place: (corner: CGPoint, zoom: CGFloat)?
    var kind: ToolSettings.Kind?
    /// The card to be picked as soon as the canvas shows it.
    var wantedCard: UUID?

    @MainActor var canvas: NoteCanvas.Coordinator? { view?.delegate as? NoteCanvas.Coordinator }

    @MainActor func rememberPlace() {
        reader?.moveCanvas()
        if let view, view.bounds.width > 0 { place = (view.corner, view.zoomScale) }
    }
}

/// A canvas that can be zoomed out until the page fits its width.
final class PageCanvas: PKCanvasView {
    var pageSize = notePageSize
    /// Whether a note opens with its full width visible instead of at 100%.
    var opensFitted = false
    private var fit: CGFloat?
    /// Empty space above the page, where the options of the tools float at first.
    static let margin: CGFloat = 56
    /// The paper goes on behind the options of the tools, instead of an empty strip. Below the writing, which can reach over the edge of the page.
    let head = UIView()
    /// Hides the end of the page before in that place.
    private let headCover = UIView()
    /// Of each page, or only one for all.
    var paperColors = [UIColor.white] {
        didSet { setNeedsLayout() }
    }
    /// Called once the size is known, which the place shown depends on.
    var onFirstFit: () -> Void = {}
    /// The point of the page between the two fingers when the pinch began.
    private var pinched = CGPoint.zero
    /// The places of the pages in the note.
    private(set) var frames: [CGRect] = []
    /// Whether the pages are turned like those of a book. Then only one is shown, and scrolling ends at its edges.
    private(set) var flips = false
    /// The page that is shown then.
    private(set) var page = 0 {
        didSet {
            if page != oldValue { report(page) }
        }
    }
    /// The page that `onPage` was told last.
    private var reported = 0
    private func report(_ page: Int) {
        let onPage = onPage
        reported = page
        // Can come while SwiftUI is updating this view.
        DispatchQueue.main.async { onPage(page) }
    }
    var onPage: (Int) -> Void = { _ in }
    /// The page to show once the pages have changed.
    var wantedPage: Int?
    /// Hide the pages before and after the one that is shown.
    private let curtains = [UIView(), UIView()]
    private var placedSize = CGSize.zero
    /// Its own, because that of the window is shared with the note beside this one.
    private let steps = UndoManager()
    override var undoManager: UndoManager? { steps }

    private func placeHead() {
        if headCover.superview == nil {
            [head, headCover].forEach { $0.isUserInteractionEnabled = false }
            headCover.layer.zPosition = 10
            addSubview(headCover)
        }
        let shown = flips ? page : 0
        let color = paperColors.indices.contains(shown) ? paperColors[shown] : paperColors.first
        [head, headCover].forEach { $0.backgroundColor = color }
        let top = flips && frames.indices.contains(page) ? frames[page].minY * zoomScale : 0
        let place = CGRect(x: 0, y: top - Self.margin, width: contentSize.width, height: Self.margin)
        if head.frame != place { head.frame = place }
        // Not over the space between the pages.
        let covered = CGRect(x: 0, y: place.minY, width: place.width, height: max(Self.margin - Paper.gap * zoomScale, 0))
        if headCover.frame != covered { headCover.frame = covered }
        headCover.isHidden = !flips || page == 0
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        defer {
            placeHead()
            if !flips, bounds.height > 0, visiblePage != reported { report(visiblePage) }
        }
        fitWidth()
        guard bounds.size != placedSize else { return }
        placedSize = bounds.size
        placePage()
    }

    /// The part of the note on the screen.
    var visibleArea: CGRect {
        CGRect(origin: corner, size: CGSize(width: bounds.width / zoomScale, height: bounds.height / zoomScale))
    }

    /// The page in the middle of the screen.
    var visiblePage: Int { flips ? page : position(at: pagePoint(at: CGPoint(x: 0, y: bounds.height / 2)).y) }

    private func position(at y: CGFloat) -> Int { frames.lastIndex { $0.minY <= y } ?? 0 }

    func setPages(_ frames: [CGRect], flips: Bool) {
        guard frames != self.frames || flips != self.flips || wantedPage != nil else { return }
        let page = visiblePage
        self.frames = frames
        self.flips = flips
        self.page = min(page, max(frames.count - 1, 0))
        placePage()
        // Pages may have been deleted below this place.
        if !flips { contentOffset.y = min(contentOffset.y, rows.upperBound) }
        if let wantedPage { show(page: wantedPage) }
        wantedPage = nil
    }

    /// How far up and down the page can be scrolled.
    private var rows: ClosedRange<CGFloat> {
        guard flips, frames.indices.contains(page) else { return -Self.margin...max(contentSize.height - bounds.height, -Self.margin) }
        let top = frames[page].minY * zoomScale - Self.margin
        return top...max(frames[page].maxY * zoomScale - bounds.height, top)
    }

    /// Keeps the other pages out of sight.
    func placePage() {
        curtains.forEach { $0.isHidden = !flips }
        guard flips, frames.indices.contains(page) else {
            let inset = UIEdgeInsets(top: Self.margin, left: 0, bottom: 0, right: 0)
            if contentInset != inset { contentInset = inset }
            return
        }
        let (x, y) = (contentOffset.x, contentOffset.y)
        let (top, bottom) = (frames[page].minY * zoomScale, frames[page].maxY * zoomScale)
        contentInset = UIEdgeInsets(top: Self.margin - top, left: 0, bottom: bottom - contentSize.height, right: 0)
        contentOffset = CGPoint(x: x, y: min(max(y, rows.lowerBound), rows.upperBound))
        for (curtain, y) in zip(curtains, [top - Self.margin - bounds.height, bottom]) {
            if curtain.superview == nil {
                curtain.backgroundColor = .systemGray5
                curtain.isUserInteractionEnabled = false
                curtain.layer.zPosition = 10
                addSubview(curtain)
            }
            curtain.frame = CGRect(x: -bounds.width, y: y, width: contentSize.width + bounds.width * 2, height: bounds.height)
        }
    }

    func show(page new: Int) {
        guard frames.indices.contains(new) else { return }
        page = new
        placePage()
        setContentOffset(CGPoint(x: contentOffset.x, y: min(frames[new].minY * zoomScale - Self.margin, rows.upperBound)), animated: false)
    }

    /// Scrolls to a part of the note.
    func reveal(_ place: CGRect, animated: Bool) {
        var area = place.applying(CGAffineTransform(scaleX: zoomScale, y: zoomScale)).insetBy(dx: -40, dy: -80)
        if flips, !frames.isEmpty {
            page = position(at: place.midY)
            placePage()
            area = area.intersection(frames[page].applying(CGAffineTransform(scaleX: zoomScale, y: zoomScale)))
        }
        scrollRectToVisible(area, animated: animated)
    }

    /// Whether the page cannot be scrolled further to that side.
    func isAtEdge(forward: Bool) -> Bool {
        forward ? contentOffset.x >= contentSize.width - bounds.width - 1 : contentOffset.x <= 1
    }

    /// Slides to another page, from where the finger has dragged this one.
    func turn(to new: Int, from distance: CGFloat) {
        let side = new > page ? bounds.width : -bounds.width
        let old = snapshotView(afterScreenUpdates: false)
        if let old {
            old.center = CGPoint(x: center.x + distance, y: center.y)
            superview?.insertSubview(old, aboveSubview: self)
        }
        transform = .identity
        show(page: new)
        contentOffset.x = side > 0 ? 0 : max(contentSize.width - bounds.width, 0)
        transform = CGAffineTransform(translationX: distance + side, y: 0)
        UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            old?.center.x = self.center.x - side
            self.transform = .identity
        } completion: { _ in old?.removeFromSuperview() }
    }

    private func fitWidth() {
        let newFit = min(bounds.width / pageSize.width, 1)
        guard newFit > 0, newFit != fit else { return }
        let isFirst = fit == nil
        // Stays fitted when the sidebar or the orientation changes the width.
        let wasFitted = fit.map { abs(zoomScale - $0) < 0.001 } ?? opensFitted
        fit = newFit
        minimumZoomScale = newFit
        maximumZoomScale = 5
        if wasFitted || zoomScale < newFit { zoomScale = newFit }
        guard isFirst else { return }
        contentOffset = CGPoint(x: 0, y: -Self.margin)
        pinchGestureRecognizer?.addTarget(self, action: #selector(pinch))
        onFirstFit()
    }

    /// The point of the note in the top left corner. The margin above a page would belong to the page before it.
    var corner: CGPoint {
        var point = pagePoint(at: .zero)
        let start = pagePoint(at: CGPoint(x: 0, y: Self.margin)).y
        if let page = frames.first(where: { abs($0.minY - start) < 3 }) { point.y = page.minY }
        if flips, frames.indices.contains(page) { point.y = max(point.y, frames[page].minY) }
        return point
    }

    /// Zooms around the middle of the visible part.
    func zoom(to scale: CGFloat) {
        let middle = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
        zoom(to: scale, keeping: pagePoint(at: middle), at: middle)
    }

    /// Zooms and puts a point of the note in the top left corner, or the start of a page below the margin.
    func show(_ point: CGPoint, zoom: CGFloat) {
        if flips {
            page = position(at: point.y)
            placePage()
        }
        let isStart = frames.contains { abs($0.minY - point.y) < 3 }
        self.zoom(to: zoom, keeping: point, at: CGPoint(x: 0, y: isStart ? Self.margin : 0))
    }

    private func pagePoint(at point: CGPoint) -> CGPoint {
        CGPoint(x: (contentOffset.x + point.x) / zoomScale, y: (contentOffset.y + point.y) / zoomScale)
    }

    private func zoom(to scale: CGFloat, keeping page: CGPoint, at point: CGPoint) {
        zoomScale = min(max(scale, minimumZoomScale), maximumZoomScale)
        contentOffset = CGPoint(
            x: min(max(page.x * zoomScale - point.x, 0), max(contentSize.width - bounds.width, 0)),
            y: min(max(page.y * zoomScale - point.y, rows.lowerBound), rows.upperBound)
        )
    }

    /// PKCanvasView recognizes the pinch but does not apply its scale, so this does.
    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
        let location = gesture.location(in: self)
        let point = CGPoint(x: location.x - bounds.minX, y: location.y - bounds.minY)
        switch gesture.state {
        case .began:
            pinched = pagePoint(at: point)
            // Moving both fingers already moves the page here.
            panGestureRecognizer.isEnabled = false
        case .changed:
            // The middle jumps when one of the fingers is lifted.
            if gesture.numberOfTouches == 2 { zoom(to: gesture.scale, keeping: pinched, at: point) }
        default:
            panGestureRecognizer.isEnabled = true
        }
    }
}

/// A gauge that fills while the first or the last page is pulled further. Letting go once it is full adds a page.
final class PullHint: UIView {
    /// So long it takes at least, so that a quick swipe through the pages adds none.
    private static let duration = 0.7
    private let label = UILabel()
    private let icon = UIImageView()
    private let arrow = UIImageView()
    private let track = CAShapeLayer()
    private let ring = CAShapeLayer()
    private var pulled: CGFloat = 0
    private var filled: CGFloat = 0
    private var clock: CADisplayLink?
    private var last: CFTimeInterval = 0

    var isFull: Bool { filled >= 1 }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 170, height: 124))
        isHidden = true
        isUserInteractionEnabled = false
        backgroundColor = UIColor.systemGray5.withAlphaComponent(0.95)
        layer.cornerRadius = 20
        layer.zPosition = 11
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textAlignment = .center
        label.frame = CGRect(x: 0, y: 8, width: 170, height: 18)
        let circle = UIBezierPath(
            arcCenter: CGPoint(x: 85, y: 62), radius: 27, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
        for (line, color) in [(track, UIColor.systemGray3), (ring, UIColor.systemBlue)] {
            line.path = circle
            line.lineWidth = 3
            line.strokeColor = color.cgColor
            line.fillColor = nil
            layer.addSublayer(line)
        }
        icon.image = UIImage(systemName: "doc.badge.plus")
        icon.contentMode = .scaleAspectFit
        icon.frame = CGRect(x: 72, y: 49, width: 26, height: 26)
        arrow.contentMode = .scaleAspectFit
        arrow.tintColor = .systemBlue
        arrow.frame = CGRect(x: 75, y: 97, width: 20, height: 18)
        for view in [label, icon, arrow] as [UIView] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    /// `part` is how far the first (`start`) or last page was pulled, 1 is enough and 0 is the end of it.
    func show(_ part: CGFloat, start: Bool, flips: Bool, in area: CGRect) {
        guard part >= 0.1 else { return hide() }
        pulled = min(part, 1)
        center = flips
            ? CGPoint(x: start ? area.minX + 100 : area.maxX - 100, y: area.midY)
            : CGPoint(x: area.midX, y: start ? area.minY + 72 : area.maxY - 115)
        let direction = flips ? (start ? "right" : "left") : (start ? "down" : "up")
        arrow.image = UIImage(systemName: "arrow.\(direction)", withConfiguration: UIImage.SymbolConfiguration(weight: .bold))
        isHidden = false
        if clock == nil {
            last = CACurrentMediaTime()
            clock = CADisplayLink(target: self, selector: #selector(fill))
            clock?.add(to: .main, forMode: .common)
        }
        update()
    }

    private func hide() {
        isHidden = true
        (pulled, filled) = (0, 0)
        clock?.invalidate()
        clock = nil
    }

    /// The clock would keep this alive.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { hide() }
    }

    @objc private func fill() {
        let now = CACurrentMediaTime()
        filled += CGFloat((now - last) / Self.duration)
        last = now
        update()
    }

    private func update() {
        filled = min(filled, pulled)
        label.text = isFull ? "놓아서 페이지 추가하기" : "당겨서 페이지 추가하기"
        label.textColor = isFull ? .systemBlue : .darkGray
        icon.tintColor = isFull ? .white : .systemGray
        arrow.isHidden = isFull
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.strokeEnd = filled
        ring.fillColor = isFull ? UIColor.systemBlue.cgColor : nil
        CATransaction.commit()
    }
}

/// What selected handwriting is turned into.
enum Conversion {
    case formula, sentence, structure, graph
}

/// What the menu of a tapped text can ask the editor to do.
enum TextAction {
    case restoreInk, pickFont, editStructure, copy, delete
}

struct NoteCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    @Binding var formulas: [Formula]
    @Binding var tapes: [Tape]?
    @Binding var cards: [Card]?
    @Binding var selected: UUID?
    let pageSize: CGSize
    let pageCount: Int?
    let paper: Paper
    let paperColor: Int
    /// Of the pages added to a PDF.
    let pageStyles: [PageStyle?]?
    /// Where writing without a color of its own is white.
    let darkAreas: [CGRect]
    let pdf: URL?
    let pdfOrder: [Int]?
    let frames: [CGRect]
    /// Whether the pages are turned to the side instead of scrolled.
    let flips: Bool
    let onPage: (Int) -> Void
    /// Adds a page before the first (true) or after the last one. Nil when the note cannot have more.
    let onAddPage: ((Bool) -> Void)?
    /// The places found by a search, and which one is shown.
    let marks: [CGRect]
    let currentMark: Int
    @Binding var isReadingPDF: Bool
    let onFailure: (String) -> Void
    let tools: ToolSettings
    let fingerDraws: Bool
    let ref: CanvasRef
    let onAction: (TextAction, Formula) -> Void
    let onConvert: (PKDrawing, Conversion) -> Void
    /// Starts a structure around a point, with the line that was drawn there, if any.
    let onDraw: (CGPoint, [CGPoint]) -> Void
    let capture: (CGRect) -> UIImage
    /// A card was put down or touched, which the lasso moves.
    let onPickCard: () -> Void
    let onEditGraph: (Card) -> Void

    func makeUIView(context: Context) -> PageCanvas {
        let canvas = PageCanvas()
        canvas.drawing = drawing
        canvas.delegate = context.coordinator
        // The ink is drawn above the paper or PDF, so the canvas itself must be transparent.
        canvas.isOpaque = false
        canvas.backgroundColor = .clear
        canvas.opensFitted = pdf != nil || pageCount != nil
        canvas.overrideUserInterfaceStyle = .light
        canvas.accessibilityIdentifier = "page"
        canvas.alwaysBounceVertical = onAddPage != nil
        canvas.onPage = onPage
        canvas.onFirstFit = { [weak canvas, ref] in
            guard let place = ref.place else { return }
            canvas?.show(place.corner, zoom: place.zoom)
            // Not during the layout of the canvas.
            DispatchQueue.main.async { ref.reader?.followCanvas() }
        }
        ref.view = canvas
        context.coordinator.showPages(on: canvas)
        context.coordinator.addTextLayer(to: canvas)
        canvas.setPages(frames, flips: flips)
        return canvas
    }

    func updateUIView(_ canvas: PageCanvas, context: Context) {
        context.coordinator.parent = self
        context.coordinator.showPages(on: canvas)
        canvas.setPages(frames, flips: flips)
        canvas.drawingPolicy = fingerDraws ? .anyInput : .pencilOnly
        // Setting the tool again would interrupt a stroke in progress.
        if context.coordinator.shownTools != tools {
            context.coordinator.shownTools = tools
            canvas.tool = tools.tool
            context.coordinator.toolChanged()
        }
        context.coordinator.updateGestures()
        context.coordinator.showCards()
        context.coordinator.showTexts()
        context.coordinator.showTapes()
        context.coordinator.showMarks()
        context.coordinator.readVisiblePages()
        if let card = ref.wantedCard, tools.kind == .lasso, cards?.contains(where: { $0.id == card }) == true {
            ref.wantedCard = nil
            context.coordinator.pickCard(card)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate, UIGestureRecognizerDelegate,
        UIEditMenuInteractionDelegate, UITextViewDelegate, UIIndirectScribbleInteractionDelegate {
        var parent: NoteCanvas
        var shownTools: ToolSettings?
        private var background: PageBackground?
        private var shownPages: (size: CGSize, paper: Paper, color: Int, order: [Int]?, styles: [PageStyle?]?)?
        private var labels: [UUID: TextLabel] = [:]
        private let layer: TextLayer
        private let outline = SelectionOutline()
        private let tap = UITapGestureRecognizer()
        private let doubleTap = UITapGestureRecognizer()
        private let pan = UIPanGestureRecognizer()
        /// Ends typing. Only active while a text is edited.
        private let closingTap = UITapGestureRecognizer()
        private lazy var menu = UIEditMenuInteraction(delegate: self)
        private var menuIsOpen = false
        /// The keyboard input for one text, and that text as it was before.
        private var editing: (view: UITextView, before: Formula)?
        /// The text under the finger as it was when the finger landed.
        private var grabbed: (formula: Formula, handle: Handle?, start: CGPoint)?
        /// How far the dragged structure is turned.
        private var turnedBy: CGFloat?
        /// The same text at the finger's position. Saved only when the finger lifts,
        /// because every change to the note writes its file.
        private var dragged: Formula?
        /// Draws around handwriting, or moves what is picked. PencilKit's own lasso does not tell what it selected.
        private let lasso = UIPanGestureRecognizer()
        private let lassoLine = CAShapeLayer()
        private var lassoPoints: [CGPoint] = []
        /// Where the touch landed. Once the drag is recognized it can already be beside the handle.
        private var lassoStart = CGPoint.zero
        /// Moves a sticky note with a finger.
        private let cardPan = UIPanGestureRecognizer()
        /// Whether that note was not picked before, and is let go at the end.
        private var isCarrying = false
        /// What was picked with the lasso: positions in `drawing`, texts, cards, and the area around them.
        /// `capture` is what the lasso went around. With nothing there, both are the same.
        private var picked: (strokes: [Int], texts: [UUID], cards: [UUID], area: CGRect, capture: CGRect, drawing: PKDrawing)?
        /// Around what is picked, with the handles that resize and turn it.
        private let pickedOutline = SelectionOutline()
        private enum Handle { case resize, turn }
        private var grabbedHandle: Handle?
        /// Turns a drawing that ends with a pause into a clean shape.
        private let hold = HoldRecognizer()
        /// The stroke being drawn: when it began, the strokes from before it, its shape if a hold was noticed, and when it ended.
        private var drawn: (began: Date, before: Set<Date>, shape: HeldShape?, lifted: Date?)?
        /// The shape that will replace the stroke once it is finished.
        private let shapePreview = CAShapeLayer()
        /// The page as it was before the stroke. Hides the ink that the canvas draws until the tip is lifted.
        private let cover = CALayer()
        /// Marks the corners that the shape being made is joined to.
        private let cornerMark = CAShapeLayer()
        /// Picks a shape with a finger while the Pencil writes.
        private let shapeTap = UITapGestureRecognizer()
        /// A finger resting beside everything offers to paste there.
        private let pasteHold = UILongPressGestureRecognizer()
        /// Turns the page with a finger, or with two while one finger writes.
        private let turn = UIPanGestureRecognizer()
        private let pullHint = PullHint()
        /// The corners a line can be joined to while it is dragged with the shape tool.
        private var vertices: [CGPoint] = []
        private var drawPage: (CGRect, CGContext) -> Void = { _, _ in }
        /// Shows where the eraser is, also while the Pencil only hovers.
        private let eraserMark = CAShapeLayer()
        private let hover = UIHoverGestureRecognizer()
        /// The strokes that are left while whole strokes are erased, the page before that, and where the eraser was last.
        private var erasing: (left: [(stroke: PKStroke, area: CGRect)], before: PKDrawing, last: CGPoint)?
        /// Whether the touch of a tap also writes, so that a finger beside the Pencil erases nothing.
        private var tapWrites = false
        private var tapeViews: [TapeView] = []
        /// Between the paper and the ink.
        private let cardLayer = UIView()
        private var shownCards: [Card] = []
        /// Above the ink and the texts.
        private var foldedNotes: [CardView] = []
        /// The places that what is being moved can be level with, and the lines that show it.
        private var neighbors: [CGRect] = []
        private let guides = CAShapeLayer()
        /// Where the eraser was, and the tapes it has taken off since it was put down. What was below them stays.
        private var rubbed: CGPoint?
        private var peeled: [CGRect] = []
        private let markLayers = [CAShapeLayer(), CAShapeLayer()]
        private var pdfPages: PDFPages?
        /// The text selected in the PDF.
        private var quote: (text: String, area: CGRect)?
        private var reading: Task<Void, Never>?
        /// A finished drag over a page that is still being read.
        private var pendingQuote: (start: CGPoint, end: CGPoint)?
        /// A picture of what is picked while it is dragged. The original stays until the finger lifts.
        private var ghost: UIImageView?
        private var pastePoint = CGPoint.zero

        init(parent: NoteCanvas) {
            self.parent = parent
            layer = TextLayer(frame: CGRect(origin: .zero, size: parent.pageSize))
        }

        /// Puts the paper or PDF behind the ink, again when a page is added or the paper changes.
        func showPages(on canvas: PageCanvas) {
            let (size, paper, color) = (parent.pageSize, parent.paper, parent.paperColor)
            let old = shownPages
            guard old == nil || old?.size != size || old?.paper != paper || old?.color != color || old?.order != parent.pdfOrder || old?.styles != parent.pageStyles else { return }
            shownPages = (size, paper, color, parent.pdfOrder, parent.pageStyles)
            // What the cards cover can have another color now.
            shownCards = []
            let styles = parent.pageStyles ?? []
            canvas.paperColors = parent.pdf == nil ? [UIColor(Color(hex: color))] : parent.frames.indices.map {
                styles.indices.contains($0) ? UIColor(Color(hex: styles[$0]?.color ?? Paper.white)) : .white
            }
            pick([])
            pdfPages = nil
            let view: PageBackground
            if let pdf = parent.pdf, let pages = PDFPages(url: pdf, order: parent.pdfOrder, styles: parent.pageStyles) {
                pdfPages = pages
                drawPage = { pages.draw($0, in: $1) }
                view = PageBackground(size: size) { pages.draw($0, in: $1) }
            } else {
                let count = parent.pageCount ?? 1
                drawPage = { paper.draw($0, in: $1, size: size, pageCount: count, color: color) }
                view = PageBackground(size: size) { paper.draw($0, in: $1, size: size, pageCount: count, color: color) }
            }
            pinToOrigin(view)
            let scale = canvas.zoomScale
            view.transform = CGAffineTransform(scaleX: scale, y: scale)
            background?.removeFromSuperview()
            background = view
            canvas.insertSubview(view, at: 0)
            cardLayer.isUserInteractionEnabled = false
            pinToOrigin(cardLayer)
            cardLayer.bounds = CGRect(origin: .zero, size: size)
            cardLayer.transform = view.transform
            canvas.insertSubview(canvas.head, aboveSubview: view)
            canvas.insertSubview(cardLayer, aboveSubview: canvas.head)
            canvas.pageSize = size
            canvas.contentSize = CGSize(width: size.width * scale, height: size.height * scale)
            layer.bounds = CGRect(origin: .zero, size: size)
        }

        /// Scaling then keeps the top left corner in place.
        private func pinToOrigin(_ view: UIView) {
            view.layer.anchorPoint = .zero
            view.layer.position = .zero
        }

        /// The canvas only zooms the ink. The PDF and the texts have to follow.
        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            let scale = scrollView.zoomScale
            background?.transform = CGAffineTransform(scaleX: scale, y: scale)
            layer.transform = CGAffineTransform(scaleX: scale, y: scale)
            cardLayer.transform = layer.transform
            (scrollView as? PageCanvas)?.placePage()
            scrollView.accessibilityValue = "\(Int((scale * 100).rounded()))%"
        }

        /// The texts live in a layer above the ink that only takes touches on a text, so
        /// everywhere else the canvas scrolls and draws as before.
        func addTextLayer(to canvas: PKCanvasView) {
            layer.takesTouch = { [weak self] in self?.takesTouch(at: $0, isTouch: $1) ?? false }
            tap.addTarget(self, action: #selector(tapped))
            tap.require(toFail: doubleTap)
            tap.delegate = self
            doubleTap.numberOfTapsRequired = 2
            doubleTap.addTarget(self, action: #selector(doubleTapped))
            doubleTap.delegate = self
            closingTap.addTarget(self, action: #selector(closeKeyboard))
            closingTap.delegate = self
            layer.addGestureRecognizer(closingTap)
            layer.addInteraction(UIIndirectScribbleInteraction(delegate: self))
            pan.addTarget(self, action: #selector(panned))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            layer.addGestureRecognizer(tap)
            layer.addGestureRecognizer(doubleTap)
            layer.addInteraction(menu)
            layer.addGestureRecognizer(pan)
            lasso.addTarget(self, action: #selector(lassoMoved))
            lasso.maximumNumberOfTouches = 1
            lasso.delegate = self
            layer.addGestureRecognizer(lasso)
            layer.layer.addSublayer(lassoLine)
            pickedOutline.layer.zPosition = 3
            hold.space = layer
            hold.delaysTouchesEnded = false
            hold.onHold = { [weak self] in self?.straighten($0) ?? false }
            hold.onMove = { [weak self] in
                self?.showEraser(at: $0)
                self?.rub(to: $0)
                if let tip = $0 { self?.resizeShape(to: tip) } else { self?.strokeLifted() }
            }
            shapePreview.fillColor = nil
            shapePreview.lineCap = .round
            shapePreview.lineJoin = .round
            shapePreview.zPosition = 1
            layer.layer.addSublayer(shapePreview)
            // Above the ink but below the texts.
            cover.zPosition = -1
            cornerMark.zPosition = 4
            cornerMark.fillColor = UIColor.systemBlue.withAlphaComponent(0.25).cgColor
            cornerMark.strokeColor = UIColor.systemBlue.cgColor
            layer.layer.addSublayer(cornerMark)
            guides.zPosition = 4
            guides.fillColor = nil
            guides.strokeColor = UIColor.systemPink.cgColor
            layer.layer.addSublayer(guides)
            shapeTap.addTarget(self, action: #selector(shapeTapped))
            shapeTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            shapeTap.cancelsTouchesInView = false
            shapeTap.delegate = self
            canvas.addGestureRecognizer(shapeTap)
            pasteHold.addTarget(self, action: #selector(pasteHeld))
            pasteHold.allowedTouchTypes = shapeTap.allowedTouchTypes
            pasteHold.delegate = self
            canvas.addGestureRecognizer(pasteHold)
            turn.addTarget(self, action: #selector(turned))
            turn.allowedTouchTypes = shapeTap.allowedTouchTypes
            turn.delegate = self
            canvas.addGestureRecognizer(turn)
            // On the canvas, because the layer passes on the touches of a finger beside the Pencil.
            cardPan.addTarget(self, action: #selector(cardPanned))
            cardPan.maximumNumberOfTouches = 1
            cardPan.delegate = self
            canvas.addGestureRecognizer(cardPan)
            canvas.addSubview(pullHint)
            // Otherwise a palm that lands first keeps the Pencil's touches away from it.
            hold.requiresExclusiveTouchType = false
            canvas.addGestureRecognizer(hold)
            hover.addTarget(self, action: #selector(hovered))
            canvas.addGestureRecognizer(hover)
            eraserMark.name = "eraser"
            eraserMark.fillColor = UIColor.systemGray.withAlphaComponent(0.25).cgColor
            eraserMark.strokeColor = UIColor.darkGray.cgColor
            eraserMark.zPosition = 4
            layer.layer.addSublayer(eraserMark)
            for (mark, color) in zip(markLayers, [UIColor.systemYellow, .systemOrange]) {
                mark.fillColor = color.withAlphaComponent(0.35).cgColor
                // Above the texts and tapes, which are added later.
                mark.zPosition = 2
                layer.layer.addSublayer(mark)
            }
            pinToOrigin(layer)
            canvas.addSubview(layer)
            canvas.panGestureRecognizer.require(toFail: pan)
            canvas.panGestureRecognizer.require(toFail: lasso)
            canvas.panGestureRecognizer.require(toFail: turn)
            turn.require(toFail: pan)
            turn.require(toFail: lasso)
            canvas.panGestureRecognizer.require(toFail: cardPan)
            turn.require(toFail: cardPan)
            NotificationCenter.default.addObserver(
                self, selector: #selector(keyboardShown), name: UIResponder.keyboardDidShowNotification, object: nil)
        }

        private var isTyping: Bool { parent.tools.kind == .text }

        private var isLassoing: Bool { parent.tools.kind == .lasso }
        /// Tools whose drags are handled here instead of by the canvas.
        private var isPicking: Bool {
            isLassoing || isShaping || isTaping || isDrawingStructure || isErasingStrokes || [.select, .read, .sticky].contains(parent.tools.kind)
        }
        private var isDrawingStructure: Bool { parent.tools.kind == .structure }
        private var isErasingStrokes: Bool {
            parent.tools.kind == .eraser && (parent.tools.erasesStrokes || parent.tools.erasesHighlighterOnly)
        }
        private var isSticking: Bool { parent.tools.kind == .sticky }
        private var isTaping: Bool { parent.tools.kind == .tape }
        private var isWriting: Bool { parent.tools.kind == .pen || parent.tools.kind == .highlighter }
        private var isShaping: Bool { parent.tools.kind == .shape }

        func toolChanged() {
            pick([])
            pendingQuote = nil
            showEraser(at: nil)
            guard editing != nil else { return }
            DispatchQueue.main.async { self.closeKeyboard() }
        }

        @objc private func closeKeyboard() {
            editing?.view.resignFirstResponder()
        }

        /// Also deselects when a touch lands beside the texts.
        private func takesTouch(at point: CGPoint, isTouch: Bool) -> Bool {
            // While typing, touches beside the text end it or are handwriting for it.
            if editing != nil || tape(at: point) != nil || text(at: point) != nil || card(at: point)?.isFolded == true { return true }
            if isTouch, parent.selected != nil {
                DispatchQueue.main.async { self.parent.selected = nil }
            }
            // A shape that was picked while writing is let go by the next touch beside it.
            if isWriting, let area = picked?.area {
                let writes = writesOnPicked(at: point)
                if !writes, area.contains(point) || isOnPickedHandle(point) { return true }
                if isTouch { DispatchQueue.main.async { if self.isWriting { self.pick([]) } } }
                // While its menu is open, a touch outside this layer would only close the menu and not drag the note.
                if writes { return menuIsOpen }
            }
            // The touch that closes the menu must not draw either.
            return menuIsOpen || isTyping || isPicking
        }

        /// Remembers the text here, because the finger may have left the handle once the drag is recognized.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            let point = touch.location(in: layer)
            if gesture == shapeTap || gesture == pasteHold || gesture == turn { return true }
            if gesture == tap {
                tapWrites = touch.type == .pencil || parent.fingerDraws
                return true
            }
            if gesture == lasso || gesture == cardPan, gesture.numberOfTouches == 0 { lassoStart = point }
            if gesture == cardPan { return movesCard(touch, at: point) }
            // Beside the texts a single tap then does not have to wait for a second one.
            if gesture == doubleTap { return text(at: point) != nil || isLassoing && sticky(at: point) != nil }
            if gesture == closingTap {
                guard let frame = editing?.view.frame else { return false }
                // The dot of an i is a tap too, so near the text the Pencil always writes.
                return !(touch.type == .pencil ? writingArea(around: frame) : frame).contains(point)
            }
            // The text goes along with its note.
            if gesture == pan, movesCard(touch, at: point) { return false }
            let isPicked = picked?.area.contains(point) == true || isOnPickedHandle(point)
            // Where a finger scrolls, it only selects when it lands on text of the PDF.
            if gesture == lasso, parent.tools.kind == .select, touch.type != .pencil, !parent.fingerDraws {
                return pdfPages?.hasText(at: point) == true && sticky(at: point) == nil
            }
            if gesture == lasso, isWriting { return isPicked && !writesOnPicked(at: point) }
            // There a finger only moves the shape that was just placed.
            if gesture == lasso, isShaping, touch.type != .pencil, !parent.fingerDraws { return isPicked }
            // A tape can also begin on a text, to cover it.
            if gesture == lasso { return isPicked || isTaping || text(at: point) == nil }
            // A second finger must not replace the text that is being dragged.
            if gesture.numberOfTouches == 0 { grabbed = isPicked || isTaping ? nil : text(at: point).map { ($0.formula, $0.handle, point) } }
            // Beside the texts, which only the text tool allows here, a drag scrolls.
            return grabbed != nil
        }

        /// A note that was picked while writing only keeps its handle, so the Pencil writes on it instead of dragging it.
        private func writesOnPicked(at point: CGPoint) -> Bool {
            guard isWriting, let picked, !picked.cards.isEmpty else { return false }
            return picked.area.contains(point) && !isOnPickedHandle(point)
        }

        private func isOnPicked(_ point: CGPoint) -> Bool {
            hasPicked && (picked?.area.contains(point) == true || isOnPickedHandle(point))
        }

        /// Whether a drag from here moves a sticky note, or what is picked, without the lasso.
        private func movesCard(_ touch: UITouch, at point: CGPoint) -> Bool {
            let type = NSNumber(value: touch.type.rawValue)
            guard cardPan.isEnabled, cardPan.allowedTouchTypes.contains(type) else { return false }
            if isOnPicked(point), !writesOnPicked(at: point) { return !(lasso.isEnabled && lasso.allowedTouchTypes.contains(type)) }
            guard tape(at: point) == nil, let card = self.card(at: point), card.color != nil else { return false }
            // A chosen text is moved by itself, and so is one that only reaches over the note.
            guard let text = self.text(at: point)?.formula else { return true }
            return text.id != parent.selected && sheet?.contents(of: [card.id]).texts.contains(text.id) == true
        }

        /// The topmost text at a point on the page, and the handle of it that the point is on.
        private func text(at point: CGPoint) -> (formula: Formula, handle: Handle?)? {
            // Not through a tape.
            guard tape(at: point) == nil else { return nil }
            let placed = parent.formulas.filter { $0.ink != nil }
            if let formula = placed.first(where: { $0.id == parent.selected }), let frame = formula.layout?.frame {
                let corner = SelectionOutline.frame(around: frame)
                let resize = hypot(point.x - corner.maxX, point.y - corner.maxY)
                let turn = formula.structure == nil ? .infinity : hypot(point.x - corner.minX, point.y - corner.maxY)
                if min(resize, turn) <= 22 / layer.transform.a { return (formula, turn < resize ? .turn : .resize) }
            }
            guard card(at: point)?.isFolded != true else { return nil }
            let hit = placed.last {
                guard let frame = $0.layout?.frame, frame.insetBy(dx: -6, dy: -6).contains(point) else { return false }
                return !notes(over: frame, in: parent.cards).contains { $0.contains(point) }
            }
            return hit.map { ($0, nil) }
        }

        @objc private func tapped() {
            let point = tap.location(in: layer)
            // A folded note opens at once with every tool.
            if tape(at: point) == nil, text(at: point) == nil, let card = card(at: point), card.isFolded { return fold(card) }
            if (picked?.area ?? quote?.area)?.contains(point) == true {
                showMenu(at: point)
                return
            }
            let hadPicked = picked != nil
            pick([])
            if let tape = tape(at: point) { return touch(tape) }
            let formula = text(at: point)?.formula
            if isShaping || isLassoing, formula == nil, pickShape(at: point) { return showMenu(at: point) }
            if formula == nil, let card = card(at: point) {
                if isLassoing { return pickCard(card.id) }
                if isSticking {
                    parent.ref.wantedCard = card.id
                    return parent.onPickCard()
                }
            }
            if isSticking, formula == nil { return stick(at: point) }
            // The first tap beside a shape only lets go of it.
            if isShaping, formula == nil, !hadPicked, let canvas = layer.superview as? PKCanvasView {
                // Looks the same size at every zoom.
                place(parent.tools.shape.shapes(
                    at: point, size: min(120 / canvas.zoomScale, parent.pageSize.width / 2), on: parent.pageSize))
            }
            if isLassoing, formula == nil, UIPasteboard.general.contains(pasteboardTypes: [Self.inkType]) {
                showPasteMenu(at: point)
            }
            if isTyping, formula == nil { type(at: point) }
            if isDrawingStructure, formula == nil { parent.onDraw(point, []) }
            if isErasingStrokes, formula == nil, tapWrites {
                beginErasing(at: point)
                erase(to: point)
                endErasing()
            }
            guard let formula, let frame = formula.layout?.frame else { return }
            parent.selected = formula.id
            if isDrawingStructure, formula.structure != nil { return parent.onAction(.editStructure, formula) }
            showMenu(at: CGPoint(x: frame.midX, y: frame.minY))
        }

        @objc private func shapeTapped() {
            let point = shapeTap.location(in: layer)
            if pickShape(at: point) { return showMenu(at: point) }
            if let note = sticky(at: point) { pickCard(note.id) }
        }

        @objc private func pasteHeld() {
            guard pasteHold.state == .began else { return }
            pick([])
            parent.selected = nil
            showPasteMenu(at: pasteHold.location(in: layer))
        }

        /// How far over the first or last page it must be pulled to add one.
        private static let pull: CGFloat = 130

        @objc private func turned() {
            guard let canvas = layer.superview as? PageCanvas else { return }
            let (x, speed) = (turn.translation(in: canvas.superview).x, turn.velocity(in: canvas.superview).x)
            let new = canvas.page + (x < 0 ? 1 : -1)
            let exists = canvas.frames.indices.contains(new)
            let pulled = !exists && parent.onAddPage != nil ? -x / (Self.pull * 2) : 0
            switch turn.state {
            case .began, .changed:
                if turn.state == .began {
                    pick([])
                    parent.selected = nil
                }
                canvas.transform = CGAffineTransform(translationX: exists ? x : x * 0.4, y: 0)
                showPull(pulled, on: canvas)
            case .ended where exists && (abs(x) > canvas.bounds.width / 4 || abs(speed) > 500 && speed * x > 0):
                canvas.turn(to: new, from: x)
            default:
                let adds = turn.state == .ended && pullHint.isFull
                showPull(0, on: canvas)
                UIView.animate(withDuration: 0.2) { canvas.transform = .identity }
                if adds { parent.onAddPage?(pulled < 0) }
            }
        }

        private func showPull(_ part: CGFloat, on canvas: UIScrollView) {
            pullHint.show(abs(part), start: part < 0, flips: parent.flips,
                          in: canvas.bounds.inset(by: UIEdgeInsets(top: PageCanvas.margin, left: 0, bottom: 0, right: 0)))
        }

        /// How far the pages are pulled beyond their end, or below 0 beyond their start. 1 and -1 add a page.
        private func pulledPast(_ canvas: UIScrollView) -> CGFloat {
            guard !parent.flips, parent.onAddPage != nil else { return 0 }
            let start = -canvas.adjustedContentInset.top
            let end = max(canvas.contentSize.height + canvas.adjustedContentInset.bottom - canvas.bounds.height, start)
            let y = canvas.contentOffset.y
            return (y - min(max(y, start), end)) / Self.pull
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !parent.flips else { return }
            let part = scrollView.isTracking ? pulledPast(scrollView) : 0
            if part != 0 || !pullHint.isHidden { showPull(part, on: scrollView) }
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            if gesture == turn {
                guard let canvas = layer.superview as? PageCanvas else { return false }
                let speed = turn.velocity(in: canvas)
                return abs(speed.x) > abs(speed.y) * 1.5 && canvas.isAtEdge(forward: speed.x < 0)
            }
            if gesture == pasteHold {
                let point = pasteHold.location(in: layer)
                return picked?.area.contains(point) != true && !isOnPickedHandle(point) && tape(at: point) == nil && text(at: point) == nil
                    && (UIPasteboard.general.contains(pasteboardTypes: [Self.inkType]) || UIPasteboard.general.hasStrings)
            }
            guard gesture == shapeTap, let canvas = layer.superview as? PKCanvasView else { return true }
            let point = shapeTap.location(in: layer)
            // Those have their own taps.
            guard picked == nil, tape(at: point) == nil, text(at: point) == nil else { return false }
            return sticky(at: point) != nil || !canvas.drawing.shape(at: point, within: 16 / canvas.zoomScale).isEmpty
        }

        /// On a shape or a note the canvas must not open its own menu.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            // Its own menu pastes only ink. Which kind of recognizer opens that one is not documented.
            if gesture == pasteHold { return !(other is UIPanGestureRecognizer || other is UIPinchGestureRecognizer) }
            return gesture == shapeTap && other is UITapGestureRecognizer
        }

        /// Picks the shape at a point, to be moved and resized.
        private func pickShape(at point: CGPoint) -> Bool {
            guard let canvas = layer.superview as? PKCanvasView else { return false }
            if sticky(at: point) == nil, var sheet {
                let strokes = sheet.pull(at: point, within: 16 / canvas.zoomScale)
                if !strokes.isEmpty {
                    change(to: sheet)
                    pick(strokes)
                    return true
                }
            }
            let strokes = canvas.drawing.shape(at: point, within: 16 / canvas.zoomScale)
            guard !strokes.isEmpty else { return false }
            pick(strokes)
            return true
        }

        private func showMenu(at point: CGPoint) {
            menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
        }

        private func showPasteMenu(at point: CGPoint) {
            pastePoint = point
            menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: "paste" as NSString, sourcePoint: point))
        }

        func editMenuInteraction(
            _ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
            suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            if configuration.identifier as? String == "paste" {
                // With any other identifier, what another app copied reads as nothing.
                return UIMenu(children: [UIAction(title: "붙여넣기", identifier: .paste) { [weak self] _ in self?.paste() }])
            }
            if picked != nil { return pickedMenu }
            if let quote {
                return UIMenu(children: [UIAction(title: "복사") { _ in UIPasteboard.general.string = quote.text }])
            }
            guard let formula = parent.formulas.first(where: { $0.id == parent.selected }) else { return nil }
            func item(_ title: String, _ action: TextAction, _ attributes: UIMenuElement.Attributes = []) -> UIAction {
                UIAction(title: title, attributes: attributes) { [weak self] _ in self?.parent.onAction(action, formula) }
            }
            let copyItem = UIAction(title: "복사") { [weak self] _ in self?.copy(PKDrawing(), [formula]) }
            if formula.structure != nil {
                return UIMenu(children: [
                    item("편집", .editStructure), copyItem, item("SMILES 복사", .copy), item("삭제", .delete, .destructive)
                ])
            }
            let isTyped = formula.area == nil
            return UIMenu(children: [UIAction(title: "수정") { [weak self] _ in self?.edit(formula.id) }]
                + (isTyped ? [] : [item("필기로 되돌리기", .restoreInk)])
                + [item("글꼴", .pickFont), copyItem, item("삭제", .delete, .destructive)])
        }

        /// Keeps the menu beside the text instead of on it.
        func editMenuInteraction(
            _ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration
        ) -> CGRect {
            if configuration.identifier as? String == "paste" { return CGRect(origin: configuration.sourcePoint, size: .zero) }
            if let area = picked?.area ?? quote?.area, let canvas = layer.superview {
                // Only the visible part, or the menu of a large selection would be off the screen.
                let visible = layer.convert(canvas.bounds, from: canvas).intersection(area)
                return visible.isNull ? area : visible
            }
            let frame = parent.formulas.first { $0.id == parent.selected }?.layout?.frame
            return frame.map(SelectionOutline.frame) ?? CGRect(origin: configuration.sourcePoint, size: .zero)
        }

        func editMenuInteraction(
            _ interaction: UIEditMenuInteraction, willPresentMenuFor configuration: UIEditMenuConfiguration,
            animator: any UIEditMenuInteractionAnimating
        ) {
            menuIsOpen = true
        }

        func editMenuInteraction(
            _ interaction: UIEditMenuInteraction, willDismissMenuFor configuration: UIEditMenuConfiguration,
            animator: any UIEditMenuInteractionAnimating
        ) {
            // Still open for the touch that is closing it.
            DispatchQueue.main.async { self.menuIsOpen = false }
        }

        @objc private func doubleTapped() {
            let point = doubleTap.location(in: layer)
            menu.dismissMenu()
            if let id = text(at: point)?.formula.id { edit(id) } else if let card = sticky(at: point) { type(on: card) }
        }

        /// Starts a new text whose first line is at the point.
        private func type(at point: CGPoint) {
            guard let formula = typed("", at: point) else { return }
            parent.formulas = parent.formulas.filter { !$0.isBlankTyping } + [formula]
            edit(formula.id)
        }

        /// Starts a text in the middle of a sticky note, or goes on with the one that is there.
        private func type(on card: Card) {
            pick([])
            guard let sheet else { return }
            let texts = sheet.contents(of: [card.id]).texts
            if let old = parent.formulas.last(where: { texts.contains($0.id) && $0.structure == nil }) { return edit(old.id) }
            let size = card.frame.width / 11
            let formula = Formula(
                text: "", ink: PKDrawing(), origin: CGPoint(x: card.frame.minX + size * 0.7, y: card.frame.midY - size * 0.6),
                fontSize: size, wrapWidth: card.frame.width - size * 1.4)
            parent.formulas = parent.formulas.filter { !$0.isBlankTyping } + [formula]
            edit(formula.id)
        }

        private func typed(_ text: String, at point: CGPoint) -> Formula? {
            guard let canvas = layer.superview as? UIScrollView else { return nil }
            let right = min(canvas.bounds.maxX / canvas.zoomScale, parent.pageSize.width)
            // Looks the same size at every zoom.
            let size = min(max(24 / canvas.zoomScale, 12), 60)
            let corner = CGPoint(x: point.x, y: max(point.y - size * 0.6, 0))
            return Formula(
                text: text, ink: PKDrawing(), origin: corner, fontSize: size, wrapWidth: max(right - point.x - 16, 120))
        }

        private func edit(_ id: UUID) {
            guard editing == nil, let index = parent.formulas.firstIndex(where: { $0.id == id }),
                  parent.formulas[index].structure == nil else { return }
            let before = parent.formulas[index]
            // Fixes the place and size, which otherwise follow the length of the text.
            parent.formulas[index].scaleText(by: 1)
            guard let layout = parent.formulas[index].layout else { return }
            let view = UITextView()
            view.text = before.text
            view.font = before.font(size: layout.fontSize)
            view.textColor = ink(of: before, at: layout.frame)
            view.backgroundColor = .clear
            view.textContainerInset = .zero
            view.textContainer.lineFragmentPadding = 0
            view.isScrollEnabled = false
            view.autocorrectionType = .no
            view.autocapitalizationType = .none
            view.smartQuotesType = .no
            view.smartDashesType = .no
            view.delegate = self
            layer.addSubview(view)
            editing = (view, before)
            updateGestures()
            parent.selected = nil
            showTexts()
            view.becomeFirstResponder()
        }

        func updateGestures() {
            for gesture in [tap, doubleTap, pan] { gesture.isEnabled = editing == nil }
            lasso.isEnabled = editing == nil && (isPicking || isWriting) && !isSticking
            // Where a finger writes, only the tool for the notes moves them.
            cardPan.isEnabled = editing == nil && (!parent.fingerDraws || isSticking)
            cardPan.allowedTouchTypes = (isSticking ? [UITouch.TouchType.direct, .indirectPointer, .pencil] : [.direct, .indirectPointer])
                .map { NSNumber(value: $0.rawValue) }
            shapeTap.isEnabled = editing == nil && isWriting && !parent.fingerDraws
            turn.isEnabled = editing == nil && parent.flips
            turn.minimumNumberOfTouches = parent.fingerDraws ? 2 : 1
            pasteHold.isEnabled = editing == nil
                && (isWriting && !parent.fingerDraws || isLassoing || isShaping || isTyping || isDrawingStructure)
            let drawing: [UITouch.TouchType] = parent.fingerDraws ? [.direct, .indirectPointer, .pencil] : [.pencil]
            let selecting: [UITouch.TouchType] = parent.tools.kind == .select || isShaping || isWriting ? [.direct, .indirectPointer, .pencil] : drawing
            lasso.allowedTouchTypes = selecting.map { NSNumber(value: $0.rawValue) }
            closingTap.isEnabled = editing != nil
            // With the text tool the Pencil writes text, so only a finger moves texts.
            let types: [UITouch.TouchType] = isTyping ? [.direct, .indirectPointer] : [.direct, .indirectPointer, .pencil]
            pan.allowedTouchTypes = types.map { NSNumber(value: $0.rawValue) }
            hold.allowedTouchTypes = drawing.map { NSNumber(value: $0.rawValue) }
            hold.isEnabled = editing == nil && (parent.tools.tool is PKInkingTool || parent.tools.kind == .eraser)
            hover.isEnabled = parent.tools.kind == .eraser
            (layer.superview as? PKCanvasView)?.drawingGestureRecognizer.isEnabled =
                editing == nil && !isTyping && !isPicking
        }

        /// Shows the shape that the stroke being drawn looks like, and returns whether there is one.
        /// The canvas is left alone until the tip is lifted: with the Pencil it can undo changes made during a stroke.
        private func straighten(_ points: [CGPoint]) -> Bool {
            // The Pencil may also be moving a picked shape.
            guard picked == nil, let canvas = layer.superview as? PKCanvasView, let tool = parent.tools.tool as? PKInkingTool,
                  let shape = cleanShape(points), let start = points.first, let held = points.last else { return false }
            if drawn == nil || drawn?.lifted != nil { strokeBegan(on: canvas) }
            drawn?.shape = HeldShape(shape: shape, start: start, held: held, vertices: canvas.drawing.vertices)
            coverStroke(on: canvas)
            preview(shape)
            shapePreview.strokeColor = tool.color.cgColor
            shapePreview.lineWidth = tool.strokeWidth
            return true
        }

        private func coverStroke(on canvas: PKCanvasView) {
            let area = layer.convert(canvas.bounds, from: canvas).intersection(CGRect(origin: .zero, size: parent.pageSize))
            guard !area.isEmpty else { return }
            let format = UIGraphicsImageRendererFormat()
            format.scale = canvas.traitCollection.displayScale * canvas.zoomScale
            let picture = UIGraphicsImageRenderer(bounds: area, format: format).image { context in
                drawPage(area, context.cgContext)
                shownCards.forEach { $0.drawOnPage(in: area, scale: format.scale, onDark: lies($0.frame, in: parent.darkAreas)) }
                // Without the stroke, which is only added once it is finished.
                canvas.drawing.ink(in: area, scale: format.scale).draw(in: area)
            }
            withoutAnimation {
                cover.frame = area
                cover.contents = picture.cgImage
                layer.layer.insertSublayer(cover, at: 0)
            }
        }

        private func clearPreview() {
            withoutAnimation {
                shapePreview.path = nil
                cornerMark.path = nil
                cover.removeFromSuperlayer()
                cover.contents = nil
            }
        }

        private func withoutAnimation(_ change: () -> Void) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            change()
            CATransaction.commit()
        }

        /// How near a corner has to be, the same on the screen at every zoom.
        private var snapRadius: CGFloat { 16 / layer.transform.a }

        private func markCorners(of shapes: [CleanShape], in vertices: [CGPoint]) {
            let radius = 6 / layer.transform.a
            let path = CGMutablePath()
            for shape in shapes where shape.aim != nil {
                for end in shape.points.prefix(2) where vertices.contains(end) {
                    path.addEllipse(in: CGRect(x: end.x - radius, y: end.y - radius, width: 2 * radius, height: 2 * radius))
                }
            }
            cornerMark.lineWidth = 1.5 / layer.transform.a
            cornerMark.path = path
        }

        private func preview(_ shape: CleanShape) {
            let vertices = drawn?.shape?.vertices ?? []
            let shape = shape.snapped(to: vertices, within: snapRadius)
            markCorners(of: [shape], in: vertices)
            let path = CGMutablePath()
            path.addLines(between: shape.points)
            shapePreview.path = path
        }

        /// Dragging on after the hold changes the size of the shape.
        private func resizeShape(to tip: CGPoint) {
            guard let held = drawn?.shape, drawn?.lifted == nil, let canvas = layer.superview as? PKCanvasView else { return }
            // A resting hand still trembles.
            guard held.resized != nil || hypot(tip.x - held.held.x, tip.y - held.held.y) > 10 / canvas.zoomScale,
                  let shape = held.shape.resized(from: held.held, to: tip) else { return }
            drawn?.shape?.resized = shape
            preview(shape)
        }

        private func strokeBegan(on canvas: PKCanvasView) {
            clearPreview()
            drawn = (Date(), Set(canvas.drawing.strokes.map { $0.path.creationDate }), nil, nil)
        }

        private func strokeLifted() {
            guard drawn != nil, drawn?.lifted == nil, let began = drawn?.began else { return }
            drawn?.lifted = Date()
            // The canvas adds the stroke a little later, and does not always tell when.
            Task { [weak self] in
                for delay in [0, 100, 200, 500] {
                    try? await Task.sleep(for: .milliseconds(delay))
                    guard let self, self.drawn?.began == began else { return }
                    self.finishStroke()
                }
                guard let self, let drawn = self.drawn, drawn.began == began else { return }
                if drawn.shape != nil { ShapeLog.add("감지 O · 그린 획을 찾지 못함") }
                self.drawn = nil
                self.clearPreview()
            }
        }

        /// Replaces the finished stroke by its shape when it ended with a hold. That was noticed while
        /// it was drawn, or shows in the times it was recorded with.
        private func finishStroke() {
            guard let canvas = layer.superview as? PKCanvasView, let drawn, let lifted = drawn.lifted else { return }
            var strokes = canvas.drawing.strokes
            guard let index = strokes.lastIndex(where: {
                !drawn.before.contains($0.path.creationDate) && $0.path.creationDate > drawn.began.addingTimeInterval(-60)
            }), let tool = parent.tools.tool as? PKInkingTool else { return }
            self.drawn = nil
            // The canvas needs a moment to show the shape instead of the stroke.
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(100))
                if self?.drawn == nil { self?.clearPreview() }
            }
            let points = strokes[index].path.interpolatedPoints(by: .distance(3)).map { $0.location }
            let rest = restTime(of: strokes[index], until: lifted, radius: 8 / canvas.zoomScale)
            let rough = strokes[index]
            // From the stroke itself, because the coordinates of the touches can differ from those of the ink.
            // Both begin at the same place.
            let toInk = rough.transform.inverted()
            var shift = CGPoint.zero
            if let begin = drawn.shape?.start.applying(toInk), let first = points.first {
                shift = CGPoint(x: first.x - begin.x, y: first.y - begin.y)
            }
            func onInk(_ shape: CleanShape?) -> CleanShape? {
                shape?.applying(toInk.concatenating(CGAffineTransform(translationX: shift.x, y: shift.y)))
            }
            // After a drag the stroke has a tail that does not belong to the shape.
            let resized = onInk(drawn.shape?.resized)
            guard drawn.shape != nil || rest > 0.5, let found = resized ?? cleanShape(points) ?? onInk(drawn.shape?.shape) else {
                ShapeLog.add(points, noticed: false, rest: rest, result: rest > 0.5 ? "모양 없음" : "멈춤 없음")
                return
            }
            var others = strokes
            others.remove(at: index)
            let shape = found.applying(rough.transform)
                .snapped(to: PKDrawing(strokes: others).vertices, within: snapRadius).applying(toInk)
            let clean = shape.stroke(with: tool, like: rough)
            strokes[index] = clean
            change(PKDrawing(strokes: strokes))
            Task { [weak self, weak canvas] in
                try? await Task.sleep(for: .milliseconds(500))
                let isThere = canvas?.drawing.strokes.contains {
                    abs($0.path.creationDate.timeIntervalSince(clean.path.creationDate)) < 0.001
                } == true
                let away = " · 어긋남 \(Int(shift.x)), \(Int(shift.y))" + (resized == nil ? "" : " · 크기 조절")
                let turned = rough.transform.isIdentity ? "" : " · 변환 \(String(format: "%.2f", rough.transform.a))"
                let kind: String = tool.inkType.rawValue.components(separatedBy: ".").last ?? ""
                let width: CGFloat = clean.path.first?.size.width ?? 0
                let look: String = "\(kind) " + String(format: "%.1fpt", width)
                let seen: String = self?.visibility(of: shape.applying(rough.transform), in: tool.color) ?? ""
                let result: String = isThere ? "보정함" : "보정이 되돌려짐"
                ShapeLog.add(
                    points, noticed: drawn.shape != nil, rest: rest, result: "\(result) · \(look)\(away)\(turned) · \(seen)")
            }
        }

        /// Whether the screen really shows the ink of a shape. For the record in the settings.
        private func visibility(of shape: CleanShape, in color: UIColor) -> String {
            guard let canvas = layer.superview as? PKCanvasView, shape.points.count > 1 else { return "" }
            let middle = CGPoint(x: (shape.points[0].x + shape.points[1].x) / 2, y: (shape.points[0].y + shape.points[1].y) / 2)
            let place = layer.convert(middle, to: canvas)
            guard canvas.bounds.contains(place) else { return "화면 밖" }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let area = CGRect(x: place.x - 6, y: place.y - 6, width: 12, height: 12)
            let picture = UIGraphicsImageRenderer(bounds: area, format: format).image { _ in
                canvas.drawHierarchy(in: canvas.bounds, afterScreenUpdates: false)
            }
            let side = 24
            var bytes = [UInt8](repeating: 0, count: side * side * 4)
            guard let image = picture.cgImage, let context = CGContext(
                data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return "" }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            let hex: Int = Color(color).hex
            let ink: [Int] = [hex >> 16 & 0xFF, hex >> 8 & 0xFF, hex & 0xFF]
            var isShown = false
            for start in stride(from: 0, to: bytes.count, by: 4) {
                let differences: [Int] = (0..<3).map { abs(Int(bytes[start + $0]) - ink[$0]) }
                if differences.allSatisfy({ $0 < 90 }) { isShown = true }
            }
            return isShown ? "화면에 보임" : "화면에 안 보임"
        }

        // MARK: The place of the eraser

        @objc private func hovered() {
            showEraser(at: [.began, .changed].contains(hover.state) ? hover.location(in: layer) : nil)
        }

        private func showEraser(at point: CGPoint?) {
            guard let point, parent.tools.kind == .eraser, let canvas = layer.superview as? PKCanvasView else {
                eraserMark.path = nil
                return
            }
            let zoom = canvas.zoomScale
            let radius = parent.tools.points / 2
            eraserMark.lineWidth = 1.5 / zoom
            eraserMark.contentsScale = 2 * max(zoom, 1)
            eraserMark.path = CGPath(
                ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius), transform: nil)
        }

        private func beginErasing(at point: CGPoint) {
            guard let canvas = layer.superview as? PKCanvasView else { return }
            erasing = (canvas.drawing.strokes.map { ($0, $0.renderBounds) }, canvas.drawing, point)
        }

        /// Takes away every stroke that the eraser touches on its way to the point.
        private func erase(to point: CGPoint) {
            guard let erasing, let canvas = layer.superview as? PKCanvasView else { return }
            self.erasing?.last = point
            // Nobody sees what is below a tape, also not while it comes off.
            guard !peeled.contains(where: { $0.contains(point) }), tape(at: point)?.isHiding != true else { return }
            let onlyHighlighter = parent.tools.erasesHighlighterOnly
            let left = erasing.left.filter { stroke, area in
                onlyHighlighter && stroke.ink.inkType != .marker
                    || !stroke.isTouched(from: erasing.last, to: point, within: parent.tools.points / 2, in: area)
            }
            guard left.count < erasing.left.count else { return }
            self.erasing?.left = left
            canvas.drawing = PKDrawing(strokes: left.map(\.stroke))
        }

        /// All that one movement erased is one step to undo.
        private func endErasing() {
            guard let erasing, let canvas = layer.superview as? PKCanvasView else { return }
            self.erasing = nil
            guard erasing.left.count < erasing.before.strokes.count else { return }
            parent.drawing = canvas.drawing
            let before = erasing.before
            canvas.undoManager?.registerUndo(withTarget: self) { coordinator in
                MainActor.assumeIsolated { coordinator.change(before) }
            }
        }

        private func eraseStrokes() {
            if lasso.state == .began {
                menu.dismissMenu()
                beginErasing(at: lassoStart)
            }
            erase(to: lasso.location(in: layer))
            if lasso.state != .began, lasso.state != .changed { endErasing() }
        }

        // MARK: Sticky notes, pictures and graphs

        /// The note as the canvas shows it.
        private var sheet: Sheet? {
            (layer.superview as? PKCanvasView).map { Sheet(drawing: $0.drawing, formulas: parent.formulas, cards: parent.cards ?? []) }
        }

        /// The topmost one.
        private func card(at point: CGPoint) -> Card? {
            let cards = parent.cards?.filter { $0.shown.contains(point) }
            return cards?.last(where: \.isFolded) ?? cards?.last
        }

        private func sticky(at point: CGPoint) -> Card? { card(at: point).flatMap { $0.color != nil && !$0.isFolded ? $0 : nil } }

        func showCards() {
            let cards = parent.cards ?? []
            guard cards != shownCards else { return }
            shownCards = cards
            (cardLayer.subviews + foldedNotes).forEach { $0.removeFromSuperview() }
            foldedNotes = cards.filter(\.isFolded).map(CardView.init)
            for note in foldedNotes {
                // Above the texts, which are added later, and below the tapes.
                note.layer.zPosition = 0.5
                layer.addSubview(note)
            }
            for card in cards where !card.isFolded {
                let area = card.areaBelow
                if !area.isNull {
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = 3
                    let view = UIImageView(image: UIGraphicsImageRenderer(bounds: area, format: format).image { _ in
                        card.drawBelow(in: area, scale: 3, onDark: lies(card.frame, in: parent.darkAreas))
                    })
                    view.frame = area
                    cardLayer.addSubview(view)
                }
                cardLayer.addSubview(CardView(card: card))
            }
        }

        /// Picks a card with what is written on it, and offers what can be done with it.
        func pickCard(_ id: UUID) {
            guard let inside = sheet?.contents(of: [id]) else { return }
            pick(inside.strokes, texts: inside.texts, cards: [id])
            DispatchQueue.main.async {
                guard let area = self.picked?.area else { return }
                self.showMenu(at: CGPoint(x: area.midX, y: area.minY))
            }
        }

        private func stick(at point: CGPoint) {
            guard let canvas = layer.superview as? PKCanvasView else { return }
            // Looks the same size at every zoom.
            let side = min(260 / canvas.zoomScale, parent.pageSize.width / 2)
            let corner = CGPoint(
                x: min(max(point.x - side / 2, 0), parent.pageSize.width - side),
                y: min(max(point.y - side / 2, 0), max(parent.pageSize.height - side, 0)))
            insert(Card(frame: CGRect(origin: corner, size: CGSize(width: side, height: side)), color: parent.tools.stickyColor))
        }

        /// Puts a new card on the page and picks it.
        func insert(_ card: Card) {
            guard var sheet else { return }
            sheet.put(card)
            change(to: sheet)
            parent.ref.wantedCard = card.id
            parent.onPickCard()
        }

        /// Gives a card another color or graph.
        func replace(_ card: Card) {
            guard var sheet, let index = sheet.cards.firstIndex(where: { $0.id == card.id }) else { return }
            sheet.cards[index] = card
            change(to: sheet)
            pickCard(card.id)
        }

        func fold(_ card: Card) {
            guard var sheet else { return }
            sheet.fold(card.id)
            change(to: sheet)
        }

        private func change(to sheet: Sheet) {
            var texts: [UUID: Formula?] = [:]
            for old in parent.formulas where !sheet.formulas.contains(old) {
                texts.updateValue(sheet.formulas.first { $0.id == old.id }, forKey: old.id)
            }
            for new in sheet.formulas where !parent.formulas.contains(where: { $0.id == new.id }) { texts.updateValue(new, forKey: new.id) }
            change(sheet.drawing, texts: texts, cards: sheet.cards)
        }

        /// Gives the text or the shape at a place of the window another color.
        func paint(_ color: Int, at place: CGPoint) {
            guard editing == nil, let canvas = layer.superview as? PKCanvasView,
                  canvas.bounds.contains(canvas.convert(place, from: nil)) else { return }
            let point = layer.convert(place, from: nil)
            guard tape(at: point) == nil else { return }
            if var text = self.text(at: point)?.formula {
                text.color = color
                return change(canvas.drawing, texts: [text.id: text])
            }
            guard var sheet else { return }
            let pulled = sticky(at: point) == nil ? sheet.pull(at: point, within: 16 / canvas.zoomScale) : []
            let shape = pulled.isEmpty ? sheet.drawing.shape(at: point, within: 16 / canvas.zoomScale) : pulled
            guard !shape.isEmpty else { return }
            var strokes = sheet.drawing.strokes
            for index in shape { strokes[index] = strokes[index].painted(color) }
            sheet.drawing = PKDrawing(strokes: strokes)
            _ = sheet.tuck(shape)
            change(to: sheet)
        }

        // MARK: Level with others

        /// What is near on the screen, without what is being moved.
        private func findNeighbors(except strokes: [Int], texts: [UUID], cards: [UUID]) {
            guard let canvas = layer.superview as? PageCanvas else { return }
            let area = canvas.visibleArea
            neighbors = parent.frames.filter { $0.intersects(area) }
            neighbors += canvas.drawing.shapeFrames(in: area, except: strokes)
            neighbors += parent.formulas.filter { !texts.contains($0.id) }.compactMap { $0.layout?.frame }.filter { $0.intersects(area) }
            neighbors += (parent.cards ?? []).filter { !cards.contains($0.id) }.map(\.shown).filter { $0.intersects(area) }
        }

        /// How far it has to go on to be level with a neighbor. Shows the lines to it.
        private func level(_ frame: CGRect) -> CGPoint {
            let point = 1 / layer.transform.a
            let (shift, lines) = aligned(frame, with: neighbors, within: 6 * point)
            let path = CGMutablePath()
            for (start, end) in lines { path.addLines(between: [start, end]) }
            withoutAnimation {
                guides.lineWidth = point
                guides.path = path
            }
            return shift
        }

        private func hideGuides() {
            neighbors = []
            guides.path = nil
        }

        // MARK: Tapes

        /// The eraser takes off every tape it is rubbed over. Nil when it is lifted.
        private func rub(to point: CGPoint?) {
            if rubbed == nil { peeled = [] }
            defer { rubbed = point }
            guard let point, parent.tools.kind == .eraser, !parent.tools.erasesHighlighterOnly, let tapes = parent.tapes else { return }
            let start = rubbed ?? point
            let steps = max(Int(hypot(point.x - start.x, point.y - start.y) / 4), 1)
            let way = (0...steps).map { step in
                let part = CGFloat(step) / CGFloat(steps)
                return CGPoint(x: start.x + (point.x - start.x) * part, y: start.y + (point.y - start.y) * part)
            }
            // A tape that only marks its place is not in the way of erasing there.
            let hit = tapes.filter { tape in tape.isHiding && way.contains { tape.frame.contains($0) } }
            guard !hit.isEmpty else { return }
            peeled += hit.map(\.frame)
            setTapes(tapes.filter { tape in !hit.contains { $0.id == tape.id } })
        }

        private func setTapes(_ tapes: [Tape]?) {
            let old = parent.tapes
            (layer.superview as? PKCanvasView)?.undoManager?.registerUndo(withTarget: self) { coordinator in
                MainActor.assumeIsolated { coordinator.setTapes(old) }
            }
            parent.tapes = tapes
            showTapes()
        }

        private func tape(at point: CGPoint) -> Tape? { parent.tapes?.last { $0.frame.contains(point) } }

        /// Shows what is below or covers it again. The eraser takes the tape off.
        private func touch(_ tape: Tape) {
            guard let index = parent.tapes?.firstIndex(where: { $0.id == tape.id }) else { return }
            if parent.tools.kind == .eraser, !parent.tools.erasesHighlighterOnly {
                setTapes(parent.tapes?.filter { $0.id != tape.id })
            } else {
                parent.tapes?[index].isHiding.toggle()
                showTapes()
            }
        }

        /// Puts a tape on the area of the drag.
        private func placeTape() {
            let (point, distance) = (lasso.location(in: layer), lasso.translation(in: layer))
            let start = CGPoint(x: point.x - distance.x, y: point.y - distance.y)
            let area = lassoShape([start, point], isRectangle: true).bounds
                .intersection(CGRect(origin: .zero, size: parent.pageSize))
            if lasso.state == .began || lasso.state == .changed {
                showLine(UIBezierPath(rect: area.isNull ? .zero : area))
                return
            }
            pick([])
            // Smaller than that was a slip.
            guard lasso.state == .ended, area.width >= 10, area.height >= 10 else { return }
            parent.tapes = (parent.tapes ?? []) + [Tape(frame: area)]
            showTapes()
        }

        func showTapes() {
            let tapes = parent.tapes ?? []
            guard tapeViews.map({ $0.tape }) != tapes else { return }
            tapeViews.forEach { $0.removeFromSuperview() }
            tapeViews = tapes.map { TapeView(tape: $0) }
            tapeViews.forEach { layer.addSubview($0) }
        }

        /// Marks what a search found.
        func showMarks() {
            for (index, mark) in markLayers.enumerated() {
                let path = CGMutablePath()
                for (position, place) in parent.marks.enumerated() where (position == parent.currentMark) == (index == 1) {
                    path.addRect(place.insetBy(dx: -4, dy: -4))
                }
                mark.path = path
            }
        }

        // MARK: Handwriting and texts picked with the lasso

        private static let inkType = PKAppleDrawingTypeIdentifier as String
        private static let textsType = "com.example.ChemNote.texts"
        private static let cardsType = "com.example.ChemNote.cards"

        private var hasPicked: Bool { picked.map { !$0.strokes.isEmpty || !$0.texts.isEmpty || !$0.cards.isEmpty } ?? false }

        private var pickedCards: [Card] { (parent.cards ?? []).filter { picked?.cards.contains($0.id) == true } }

        private var pickedTexts: [Formula] {
            parent.formulas.filter { picked?.texts.contains($0.id) == true && $0.ink != nil }
        }

        private func isOnPickedHandle(_ point: CGPoint) -> Bool { pickedHandle(at: point) != nil }

        private func pickedHandle(at point: CGPoint) -> Handle? {
            guard hasPicked, let picked else { return nil }
            let resize = hypot(point.x - picked.area.maxX, point.y - picked.area.maxY)
            // Texts and cards cannot be turned.
            let turn = picked.texts.isEmpty && picked.cards.isEmpty ? hypot(point.x - picked.area.minX, point.y - picked.area.maxY) : .infinity
            // Around a narrow shape both are within reach.
            guard min(resize, turn) <= 22 / layer.transform.a else { return nil }
            return turn < resize ? .turn : .resize
        }

        private var pickedInk: PKDrawing? {
            picked.map { picked in PKDrawing(strokes: picked.strokes.map { picked.drawing.strokes[$0] }) }
        }

        private var inkBesidePicked: PKDrawing? {
            guard let picked else { return nil }
            let strokes = Set(picked.strokes)
            return PKDrawing(strokes: picked.drawing.strokes.enumerated().filter { !strokes.contains($0.offset) }.map(\.element))
        }

        /// Marks the strokes at these positions and the texts, without any the captured area, or else nothing.
        private func pick(_ strokes: [Int], texts: [UUID] = [], cards: [UUID] = [], capture: CGRect? = nil) {
            if let old = picked, strokes.isEmpty, texts.isEmpty, cards.isEmpty { letGo(old.strokes, of: old.drawing) }
            quote = nil
            picked = nil
            lassoLine.path = nil
            pickedOutline.removeFromSuperview()
            guard let canvas = layer.superview as? PKCanvasView else { return }
            let drawing = canvas.drawing
            var area = strokes.reduce(CGRect.null) { $0.union(drawing.strokes[$1].renderBounds) }
            for text in parent.formulas where texts.contains(text.id) { area = area.union(text.layout?.frame ?? .null) }
            for card in parent.cards ?? [] where cards.contains(card.id) { area = area.union(card.shown) }
            if !area.isNull {
                area = area.insetBy(dx: -12, dy: -12)
                pickedOutline.transform = .identity
                pickedOutline.frame = area
                pickedOutline.canTurn = texts.isEmpty && cards.isEmpty
                layer.addSubview(pickedOutline)
            } else if let capture {
                area = capture
                showLine(UIBezierPath(roundedRect: area, cornerRadius: 6))
            } else {
                return
            }
            picked = (strokes, texts, cards, area, capture ?? area, drawing)
        }

        /// A shape that is let go over a sticky note goes below it.
        private func letGo(_ strokes: [Int], of drawing: PKDrawing) {
            guard parent.cards?.contains(where: { $0.color != nil && !$0.isFolded }) == true else { return }
            let old = drawing.strokes
            guard strokes.contains(where: { old[$0].isShape }) else { return }
            tuck(strokes, at: strokes.map { old[$0].renderBounds })
        }

        private func tuck(_ strokes: [Int], at places: [CGRect]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                // What is picked again, or something else, stays as it is.
                // shortcut: a shape then stays above the note until it is let go the next time.
                guard let self, picked == nil, let canvas = layer.superview as? PKCanvasView else { return }
                // The Pencil can undo changes made during its stroke.
                if drawn != nil || erasing != nil || canvas.drawingGestureRecognizer.numberOfTouches > 0 { return tuck(strokes, at: places) }
                let all = canvas.drawing.strokes
                guard strokes.allSatisfy({ $0 < all.count }), strokes.map({ all[$0].renderBounds }) == places,
                      var sheet, sheet.tuck(strokes) else { return }
                change(to: sheet)
            }
        }

        private func showLine(_ path: UIBezierPath) {
            // As thin at every zoom.
            let point = 1 / layer.transform.a
            lassoLine.lineWidth = 1.5 * point
            lassoLine.lineDashPattern = [NSNumber(value: 6 * point), NSNumber(value: 4 * point)]
            lassoLine.fillColor = nil
            lassoLine.strokeColor = UIColor.systemBlue.cgColor
            lassoLine.path = path.cgPath
        }

        /// Selects the text of the PDF from where the drag began.
        private func selectText() {
            let (point, distance) = (lasso.location(in: layer), lasso.translation(in: layer))
            if lasso.state == .began {
                menu.dismissMenu()
                lassoPoints = [CGPoint(x: point.x - distance.x, y: point.y - distance.y)]
                pendingQuote = nil
                readVisiblePages()
            }
            guard let start = lassoPoints.first else { return }
            showQuote(from: start, to: point)
            guard lasso.state != .began, lasso.state != .changed else { return }
            lassoPoints = []
            if lasso.state != .ended {
                pick([])
            } else if let quote {
                showMenu(at: CGPoint(x: quote.area.midX, y: quote.area.minY))
            } else if reading != nil {
                pendingQuote = (start, point)
            }
        }

        private func showQuote(from start: CGPoint, to point: CGPoint) {
            pick([])
            if let found = pdfPages?.text(from: start, to: point) {
                quote = (found.text, found.lines.reduce(.null) { $0.union($1) })
                let path = CGMutablePath()
                path.addRects(found.lines)
                lassoLine.strokeColor = nil
                lassoLine.fillColor = UIColor.systemBlue.withAlphaComponent(0.25).cgColor
                lassoLine.path = path
            }
        }

        /// Reads the visible pages of a scan one after another, so that their text can be selected.
        func readVisiblePages() {
            guard parent.tools.kind == .select, reading == nil, let pdfPages, let pdf = parent.pdf,
                  let canvas = layer.superview,
                  let position = pdfPages.unread(in: layer.convert(canvas.bounds, from: canvas)) else { return }
            let order = parent.pdfOrder
            reading = Task {
                parent.isReadingPDF = true
                let result = await inBackground { try PDFPages(url: pdf, order: order)?.readWords(at: position) ?? [] }
                parent.isReadingPDF = false
                reading = nil
                // Also after a failure, or it would be tried again without end.
                pdfPages.words[position] = (try? result.get()) ?? []
                if case .failure(let error) = result { parent.onFailure(error.localizedDescription) }
                if let pendingQuote {
                    showQuote(from: pendingQuote.start, to: pendingQuote.end)
                    if let quote {
                        self.pendingQuote = nil
                        showMenu(at: CGPoint(x: quote.area.midX, y: quote.area.minY))
                    }
                }
                readVisiblePages()
                if reading == nil { self.pendingQuote = nil }
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { readVisiblePages() }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { readVisiblePages() }
            let pulled = pulledPast(scrollView)
            let adds = pullHint.isFull
            if !pullHint.isHidden { showPull(0, on: scrollView) }
            if adds { parent.onAddPage?(pulled < 0) }
        }

        /// Adds shapes with the pen, ready to be moved and resized.
        private func place(_ shapes: [CleanShape]) {
            guard let canvas = layer.superview as? PKCanvasView else { return }
            let tool = parent.tools.inkingTool
            add(PKDrawing(strokes: shapes.map { $0.stroke(with: tool) }), [], to: canvas.drawing)
        }

        /// The first line of a new structure, drawn right on the page.
        private func drawStructure() {
            if lasso.state == .began {
                menu.dismissMenu()
                lassoPoints = [lassoStart]
            }
            lassoPoints.append(lasso.location(in: layer))
            let line = UIBezierPath()
            line.move(to: lassoPoints[0])
            lassoPoints.dropFirst().forEach { line.addLine(to: $0) }
            showLine(line)
            guard lasso.state != .began, lasso.state != .changed else { return }
            let points = lassoPoints
            lassoPoints = []
            lassoLine.path = nil
            if lasso.state == .ended { parent.onDraw(CGPoint(x: line.bounds.midX, y: line.bounds.midY), points) }
        }

        @objc private func lassoMoved() {
            if isTaping { return placeTape() }
            if isDrawingStructure { return drawStructure() }
            // Also when the tool changed on the way.
            if isErasingStrokes || erasing != nil { return eraseStrokes() }
            if !isLassoing, !isShaping, !isWriting { return selectText() }
            follow(lasso)
        }

        /// A finger moves a sticky note with every tool, or what is picked with the lasso.
        @objc private func cardPanned() {
            if cardPan.state == .began {
                menu.dismissMenu()
                parent.selected = nil
                if !isOnPicked(lassoStart), let id = card(at: lassoStart)?.id, let inside = sheet?.contents(of: [id]) {
                    pick(inside.strokes, texts: inside.texts, cards: [id])
                    pickedOutline.removeFromSuperview()
                    isCarrying = true
                }
            }
            follow(cardPan)
        }

        /// Moves, resizes or turns what is picked, or draws around something else.
        private func follow(_ gesture: UIPanGestureRecognizer) {
            var point = gesture.location(in: layer)
            if isShaping {
                point.x = min(max(point.x, 0), parent.pageSize.width)
                point.y = min(max(point.y, 0), parent.pageSize.height)
            }
            var distance = gesture.translation(in: layer)
            if gesture.state == .began {
                menu.dismissMenu()
                let start = lassoStart
                grabbedHandle = isCarrying ? nil : pickedHandle(at: start)
                if let picked, hasPicked, grabbedHandle != nil || picked.area.contains(start), let ink = pickedInk {
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = 2
                    let view = UIImageView(image: UIGraphicsImageRenderer(bounds: picked.area, format: format).image { _ in
                        pickedCards.forEach { $0.draw(in: $0.shown) }
                        ink.ink(in: picked.area, scale: 2).draw(in: picked.area)
                        for text in pickedTexts {
                            guard let place = text.layout?.frame else { continue }
                            text.draw(onDark: lies(place, in: parent.darkAreas) && !liesOnCard(place, in: parent.cards))
                        }
                    })
                    view.frame = picked.area
                    view.layer.zPosition = 3
                    layer.addSubview(view)
                    ghost = view
                    if !picked.cards.isEmpty { hidePicked() }
                    let hasShape = ink.strokes.contains(where: \.isShape)
                    if hasShape || !picked.texts.isEmpty || !picked.cards.isEmpty {
                        findNeighbors(except: picked.strokes, texts: picked.texts, cards: picked.cards)
                    }
                } else {
                    pick([])
                    lassoPoints = [start]
                    vertices = (layer.superview as? PKCanvasView)?.drawing.vertices ?? []
                }
            }
            var (transform, scale) = (CGAffineTransform.identity, CGFloat(1))
            if let picked, let ghost {
                let area = picked.area
                switch grabbedHandle {
                case .turn:
                    let middle = CGPoint(x: area.midX, y: area.midY)
                    func direction(_ point: CGPoint) -> CGFloat { atan2(point.y - middle.y, point.x - middle.x) }
                    let tip = CGPoint(x: lassoStart.x + distance.x, y: lassoStart.y + distance.y)
                    let angle = levelTurn(direction(tip) - direction(lassoStart), from: pickedInk?.slant ?? 0)
                    transform = CGAffineTransform(translationX: middle.x, y: middle.y)
                        .rotated(by: angle).translatedBy(x: -middle.x, y: -middle.y)
                    // Both turn around their middle.
                    ghost.transform = CGAffineTransform(rotationAngle: angle)
                    pickedOutline.transform = ghost.transform
                case .resize:
                    // From the top left corner.
                    scale = min(max(1 + (distance.x + distance.y) / (area.width + area.height), 0.1), 10)
                    transform = CGAffineTransform(translationX: area.minX, y: area.minY)
                        .scaledBy(x: scale, y: scale).translatedBy(x: -area.minX, y: -area.minY)
                case nil:
                    let shift = level(area.insetBy(dx: 12, dy: 12).offsetBy(dx: distance.x, dy: distance.y))
                    distance = CGPoint(x: distance.x + shift.x, y: distance.y + shift.y)
                    // The middle stays on the page, so it can always be grabbed again.
                    distance.x = min(max(distance.x, -area.midX), parent.pageSize.width - area.midX)
                    distance.y = min(max(distance.y, -area.midY), parent.pageSize.height - area.midY)
                    transform = CGAffineTransform(translationX: distance.x, y: distance.y)
                }
                if grabbedHandle != .turn {
                    ghost.frame = area.applying(transform)
                    pickedOutline.frame = ghost.frame
                }
            } else if !lassoPoints.isEmpty {
                lassoPoints.append(point)
                if isShaping {
                    let path = CGMutablePath()
                    let shapes = parent.tools.shape.shapes(from: lassoPoints[0], to: point)
                        .map { $0.snapped(to: vertices, within: snapRadius) }
                    for shape in shapes { path.addLines(between: shape.points) }
                    markCorners(of: shapes, in: vertices)
                    showLine(UIBezierPath(cgPath: path))
                } else {
                    showLine(lassoShape(lassoPoints, isRectangle: parent.tools.lassoIsRectangle))
                }
            }
            guard gesture.state != .began, gesture.state != .changed else { return }
            defer {
                if isCarrying { pick([]) }
                isCarrying = false
            }
            let (isMoving, points) = (ghost != nil, lassoPoints)
            cornerMark.path = nil
            hideGuides()
            if ghost != nil, picked?.cards.isEmpty == false { showPicked() }
            ghost?.removeFromSuperview()
            ghost = nil
            lassoPoints = []
            guard gesture.state == .ended, let canvas = layer.superview as? PKCanvasView else {
                pick(picked?.strokes ?? [], texts: picked?.texts ?? [], cards: picked?.cards ?? [], capture: picked?.capture)
                return
            }
            if isMoving, let ink = pickedInk, let rest = inkBesidePicked {
                var (texts, cards) = (pickedTexts, pickedCards)
                for index in cards.indices { cards[index].transform(by: transform, scale: scale) }
                for index in texts.indices { texts[index].transformText(by: transform, scale: scale) }
                let moved = grabbedHandle != nil
                    ? PKDrawing(strokes: ink.strokes.map { $0.resized(by: transform) }) : ink.moved(by: transform)
                add(moved, texts, cards: cards, to: rest)
            } else if isShaping {
                pick([])
                // Smaller than that was a slip.
                if let start = points.first, hypot(point.x - start.x, point.y - start.y) >= 10 {
                    place(parent.tools.shape.shapes(from: start, to: point).map { $0.snapped(to: vertices, within: snapRadius) })
                }
            } else {
                let shape = lassoShape(points, isRectangle: parent.tools.lassoIsRectangle)
                let area = shape.bounds.intersection(CGRect(origin: .zero, size: parent.pageSize))
                // Smaller than that was a slip, not an area.
                let texts = parent.formulas.filter { text in
                    text.layout.map { shape.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) } == true
                }
                let cards = (parent.cards ?? []).filter { shape.contains(CGPoint(x: $0.shown.midX, y: $0.shown.midY)) }.map(\.id)
                let inside = sheet?.contents(of: cards) ?? (strokes: [], texts: [])
                pick(
                    Set(canvas.drawing.strokes(inside: shape)).union(inside.strokes).sorted(),
                    texts: Array(Set(texts.map(\.id)).union(inside.texts)), cards: cards,
                    capture: area.width >= 10 && area.height >= 10 ? area : nil)
            }
            // A shape is often adjusted several times. Its menu opens with a tap.
            if let picked, isLassoing, !isCarrying { showMenu(at: CGPoint(x: picked.area.midX, y: picked.area.minY)) }
        }

        /// Takes the picked cards and what is on them off the canvas while their picture is dragged. Nothing of this is saved.
        private func hidePicked() {
            guard let canvas = layer.superview as? PKCanvasView, let picked, let rest = inkBesidePicked else { return }
            var page = Sheet(drawing: rest, formulas: [], cards: parent.cards ?? [])
            page.remove(picked.cards)
            canvas.drawing = page.drawing
            let views = cardLayer.subviews.compactMap { $0 as? CardView } + foldedNotes
            for view in views where picked.cards.contains(view.card.id) { view.isHidden = true }
            for id in picked.texts { labels[id]?.isHidden = true }
            maskTexts(except: picked.cards)
        }

        private func showPicked() {
            guard let canvas = layer.superview as? PKCanvasView, let picked else { return }
            canvas.drawing = picked.drawing
            (cardLayer.subviews + foldedNotes).forEach { $0.isHidden = false }
            showTexts()
        }

        /// What only a single card can do.
        private var cardItems: [UIMenuElement] {
            guard let card = pickedCards.first, pickedCards.count == 1 else { return [] }
            if card.graph != nil { return [UIAction(title: "편집") { [weak self] _ in self?.parent.onEditGraph(card) }] }
            guard card.color != nil else { return [] }
            let colors = ToolSettings.stickyColors.map { name, color in
                let image = UIImage(systemName: "square.fill")?.withTintColor(UIColor(Color(hex: color)), renderingMode: .alwaysOriginal)
                return UIAction(title: name, image: image, state: card.color == color ? .on : .off) { [weak self] _ in
                    var new = card
                    new.color = color
                    self?.replace(new)
                }
            }
            let fold = UIAction(title: card.isFolded ? "펼치기" : "접기") { [weak self] _ in
                self?.fold(card)
            }
            return [fold, UIMenu(title: "색", children: colors)]
        }

        private var pickedMenu: UIMenu {
            func item(_ title: String, _ attributes: UIMenuElement.Attributes = [], _ action: @escaping (PKDrawing) -> Void) -> UIAction {
                UIAction(title: title, attributes: attributes) { [weak self] _ in
                    if let ink = self?.pickedInk { action(ink) }
                }
            }
            func remove() {
                guard let rest = inkBesidePicked, let picked else { return }
                let texts = Set(pickedTexts.map(\.id))
                var page = Sheet(drawing: rest, formulas: parent.formulas.filter { !texts.contains($0.id) }, cards: parent.cards ?? [])
                page.remove(picked.cards)
                change(to: page)
            }
            let captures = [
                item("캡처 복사") { [weak self] _ in
                    if let self, let picked { UIPasteboard.general.image = parent.capture(picked.capture) }
                },
                item("캡처 공유") { [weak self] _ in self?.shareCapture() }
            ]
            if !hasPicked { return UIMenu(children: captures) }
            let convert = UIMenu(title: "변환", children: [
                item("화학식") { [weak self] in self?.parent.onConvert($0, .formula) },
                item("구조식") { [weak self] in self?.parent.onConvert($0, .structure) },
                item("그래프") { [weak self] in self?.parent.onConvert($0, .graph) },
                item("문장·단어") { [weak self] in self?.parent.onConvert($0, .sentence) }
            ])
            // Short enough to show everything at once.
            let others: [UIMenuElement] = [
                UIMenu(title: "캡처", children: captures),
                item("잘라내기") { [weak self] in self?.copy($0, self?.pickedTexts ?? [], self?.pickedCards ?? []); remove() },
                item("복사") { [weak self] in self?.copy($0, self?.pickedTexts ?? [], self?.pickedCards ?? []) },
                item("복제") { [weak self] ink in
                    guard let self, let all = picked?.drawing else { return }
                    add(ink, pickedTexts.compactMap(\.copy), cards: pickedCards.map(\.copy), movedBy: CGPoint(x: 30, y: 30), to: all)
                },
                item("삭제", .destructive) { _ in remove() }
            ]
            let cards = cardItems
            return UIMenu(children: !cards.isEmpty ? cards + others : picked?.strokes.isEmpty == true ? others : [convert] + others)
        }

        private func shareCapture() {
            guard let picked else { return }
            let sheet = UIActivityViewController(activityItems: [parent.capture(picked.capture)], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = layer
            sheet.popoverPresentationController?.sourceRect = picked.area
            layer.window?.rootViewController?.present(sheet, animated: true)
        }

        private func copy(_ ink: PKDrawing, _ texts: [Formula], _ cards: [Card] = []) {
            var item: [String: Any] = [Self.inkType: ink.dataRepresentation()]
            let texts = texts.compactMap(\.copy)
            if !texts.isEmpty {
                item[Self.textsType] = try? JSONEncoder().encode(texts)
                // For other apps.
                item[UTType.utf8PlainText.identifier] = texts.map(\.text).joined(separator: "\n")
            }
            if !cards.isEmpty { item[Self.cardsType] = try? JSONEncoder().encode(cards.map(\.copy)) }
            UIPasteboard.general.setItems([item])
        }

        private func paste() {
            guard let canvas = layer.superview as? PKCanvasView else { return }
            defer {
                // The text tool only moves texts, so nothing else stays picked there.
                if isTyping, let picked {
                    pick([])
                    parent.selected = picked.texts.last
                }
            }
            guard let data = UIPasteboard.general.data(forPasteboardType: Self.inkType), let copied = try? PKDrawing(data: data) else {
                // From another app.
                if let text = UIPasteboard.general.string, !text.allSatisfy(\.isWhitespace), let formula = typed(text, at: pastePoint) {
                    add(PKDrawing(), [formula], to: canvas.drawing)
                }
                return
            }
            let texts = UIPasteboard.general.data(forPasteboardType: Self.textsType)
                .flatMap { try? JSONDecoder().decode([Formula].self, from: $0) } ?? []
            let cards = (UIPasteboard.general.data(forPasteboardType: Self.cardsType)
                .flatMap { try? JSONDecoder().decode([Card].self, from: $0) } ?? [])
                // The picture may be gone with the note it was copied from.
                .filter { $0.photo.map { FileManager.default.fileExists(atPath: Card.photoURL($0).path) } ?? true }
            // Copied from paper of another color, perhaps.
            let isDark = lies(CGRect(origin: pastePoint, size: .zero), in: parent.darkAreas)
            let ink = isDark || parent.pdf == nil ? copied.inked(onDark: isDark, except: cards) : copied
            let places = ink.strokes.map(\.renderBounds) + texts.compactMap { $0.layout?.frame } + cards.map(\.shown)
            let area = places.reduce(CGRect.null) { $0.union($1) }
            guard !area.isNull else { return }
            // Pasted twice they must still be different texts.
            add(ink, texts.compactMap(\.copy), cards: cards.map(\.copy), movedBy: CGPoint(x: pastePoint.x - area.midX, y: pastePoint.y - area.midY), to: canvas.drawing)
        }

        private func add(_ ink: PKDrawing, _ texts: [Formula], cards: [Card] = [], movedBy distance: CGPoint, to drawing: PKDrawing) {
            let transform = CGAffineTransform(translationX: distance.x, y: distance.y)
            var (texts, cards) = (texts, cards)
            for index in texts.indices { texts[index].transformText(by: transform, scale: 1) }
            for index in cards.indices { cards[index].transform(by: transform, scale: 1) }
            add(ink.moved(by: transform), texts, cards: cards, to: drawing)
        }

        /// Puts the ink on top of the drawing, adds or replaces the texts and cards, and picks all.
        private func add(_ ink: PKDrawing, _ texts: [Formula], cards: [Card] = [], to drawing: PKDrawing) {
            guard cards.isEmpty else {
                let own = Set(texts.map(\.id))
                var page = Sheet(drawing: drawing, formulas: parent.formulas.filter { !own.contains($0.id) }, cards: parent.cards ?? [])
                page.remove(cards.map(\.id))
                for var card in cards {
                    // Back on the page already.
                    (card.inkBelow, card.textsBelow) = (nil, nil)
                    page.put(card)
                }
                let count = page.drawing.strokes.count
                page.drawing = page.drawing.appending(ink)
                page.formulas += texts
                change(to: page)
                return pick(Array(count..<count + ink.strokes.count), texts: texts.map(\.id), cards: cards.map(\.id))
            }
            change(drawing.appending(ink), texts: Dictionary(uniqueKeysWithValues: texts.map { ($0.id, $0 as Formula?) }))
            pick(Array(drawing.strokes.count..<drawing.strokes.count + ink.strokes.count), texts: texts.map(\.id))
        }

        private func ink(of text: Formula, at place: CGRect) -> UIColor {
            text.inkColor(onDark: lies(place, in: parent.darkAreas) && !liesOnCard(place, in: parent.cards))
        }

        /// The canvas only records its own strokes for undo. Of the texts only the changed ones are given, nil removes one.
        private func change(_ drawing: PKDrawing, texts: [UUID: Formula?] = [:], cards: [Card]? = nil) {
            guard let canvas = layer.superview as? PKCanvasView else { return }
            let old = canvas.drawing
            let oldTexts = Dictionary(uniqueKeysWithValues: texts.keys.map { id in
                (id, parent.formulas.first { $0.id == id })
            })
            let oldCards = cards.map { _ in parent.cards ?? [] }
            canvas.undoManager?.registerUndo(withTarget: self) { coordinator in
                MainActor.assumeIsolated { coordinator.change(old, texts: oldTexts, cards: oldCards) }
            }
            pick([])
            canvas.drawing = drawing
            parent.drawing = drawing
            if let cards {
                parent.cards = cards
                showCards()
            }
            guard !texts.isEmpty else { return }
            var formulas = parent.formulas
            for (id, text) in texts {
                let index = formulas.firstIndex { $0.id == id }
                if let index, let text {
                    formulas[index] = text
                } else if let index {
                    formulas.remove(at: index)
                } else if let text {
                    formulas.append(text)
                }
            }
            parent.formulas = formulas
            showTexts()
        }

        // MARK: Handwriting turned into text by the system (Scribble)

        /// Stands for the empty page, where writing starts a new text.
        static let newText = UUID()

        private func writingArea(around frame: CGRect) -> CGRect { frame.insetBy(dx: -100, dy: -80) }

        func indirectScribbleInteraction(
            _ interaction: any UIInteraction, requestElementsIn rect: CGRect, completion: @escaping ([UUID]) -> Void
        ) {
            if let editing, writingArea(around: editing.view.frame).intersects(rect) {
                completion([editing.before.id])
            } else if isTyping {
                let written = parent.formulas.last { $0.layout?.frame.intersects(rect) == true }
                completion([written?.id ?? Self.newText])
            } else {
                completion([])
            }
        }

        func indirectScribbleInteraction(_ interaction: any UIInteraction, isElementFocused element: UUID) -> Bool {
            editing?.before.id == element
        }

        func indirectScribbleInteraction(_ interaction: any UIInteraction, frameForElement element: UUID) -> CGRect {
            if let editing, editing.before.id == element { return writingArea(around: editing.view.frame) }
            return parent.formulas.first { $0.id == element }?.layout?.frame ?? layer.bounds
        }

        func indirectScribbleInteraction(
            _ interaction: any UIInteraction, focusElementIfNeeded element: UUID, referencePoint: CGPoint,
            completion: @escaping ((any UIResponder & UITextInput)?) -> Void
        ) {
            if editing?.before.id != element {
                closeKeyboard()
                if element == Self.newText { type(at: referencePoint) } else { edit(element) }
            }
            completion(editing?.view)
        }

        private func setText(_ text: String, of id: UUID) {
            guard let index = parent.formulas.firstIndex(where: { $0.id == id }) else { return }
            parent.formulas[index].text = text
        }

        /// Saved while typing, so leaving the note cannot lose the change.
        func textViewDidChange(_ view: UITextView) {
            guard let editing else { return }
            // An empty text could not be found on the page again. Typed text is removed then,
            // converted text stays because its handwriting depends on it.
            let keepsOld = editing.before.area != nil && view.text.allSatisfy(\.isWhitespace)
            setText(keepsOld ? editing.before.text : view.text, of: editing.before.id)
            showTexts()
            revealCaret()
        }

        func textViewDidEndEditing(_ view: UITextView) {
            view.removeFromSuperview()
            let before = editing?.before
            editing = nil
            updateGestures()
            if parent.formulas.contains(where: \.isBlankTyping) { parent.formulas.removeAll(where: \.isBlankTyping) }
            // All that was typed is one step to undo.
            if let before, before.text != parent.formulas.first(where: { $0.id == before.id })?.text ?? "" {
                (layer.superview as? PKCanvasView)?.undoManager?.registerUndo(withTarget: self) { coordinator in
                    MainActor.assumeIsolated {
                        guard let canvas = coordinator.layer.superview as? PKCanvasView else { return }
                        coordinator.change(canvas.drawing, texts: [before.id: before.isBlankTyping ? nil : before])
                    }
                }
            }
            showTexts()
        }

        @objc private func keyboardShown() { revealCaret() }

        private func revealCaret() {
            guard let view = editing?.view, let canvas = layer.superview as? UIScrollView,
                  let end = view.selectedTextRange?.end else { return }
            let caret = view.convert(view.caretRect(for: end), to: canvas)
            guard !caret.isNull, !caret.isInfinite else { return }
            canvas.scrollRectToVisible(caret.insetBy(dx: -20, dy: -20), animated: true)
        }

        @objc private func panned() {
            let distance = pan.translation(in: layer)
            if pan.state == .began {
                parent.selected = grabbed?.formula.id
                findNeighbors(except: [], texts: [grabbed?.formula.id].compactMap { $0 }, cards: [])
            }
            guard let grabbed, let size = grabbed.formula.layout?.frame.size else { return }
            var formula = grabbed.formula
            turnedBy = nil
            switch grabbed.handle {
            case .resize:
                formula.scaleText(by: max(1 + (distance.x + distance.y) / (size.width + size.height), 0.1))
            case .turn:
                guard let structure = formula.structure, let frame = formula.layout?.frame else { return }
                let middle = CGPoint(x: frame.midX, y: frame.midY)
                func direction(_ point: CGPoint) -> CGFloat { atan2(point.y - middle.y, point.x - middle.x) }
                let angle = remainder(
                    levelTurn(direction(pan.location(in: layer)) - direction(grabbed.start), from: structure.slant), 2 * .pi)
                turnedBy = angle
                let isDone = pan.state == .ended
                // The library is only asked once, because it is slower than the finger.
                let turned = isDone ? Chemistry.change(structure, "turn", 0, Double(angle) * 180 / .pi) : structure.turned(by: angle)
                formula.turn(to: turned ?? structure, on: parent.pageSize)
            case nil:
                formula.moveText(by: CGSize(width: distance.x, height: distance.y), on: parent.pageSize)
                if let frame = formula.layout?.frame {
                    let shift = level(frame)
                    formula.moveText(by: CGSize(width: shift.x, height: shift.y), on: parent.pageSize)
                }
            }
            switch pan.state {
            case .began, .changed:
                dragged = formula
            case .ended:
                if let index = parent.formulas.firstIndex(where: { $0.id == formula.id }) {
                    parent.formulas[index] = formula
                }
                fallthrough
            default:
                self.grabbed = nil
                hideGuides()
                dragged = nil
                turnedBy = nil
            }
            showTexts()
        }

        /// The layer is part of the canvas, so the texts scroll with the ink.
        func showTexts() {
            let formulas = parent.formulas.map { $0.id == dragged?.id ? dragged ?? $0 : $0 }
            for (id, label) in labels where !formulas.contains(where: { $0.id == id && $0.ink != nil }) {
                label.removeFromSuperview()
                labels[id] = nil
            }
            outline.removeFromSuperview()
            for formula in formulas {
                guard let layout = formula.layout else { continue }
                let label = labels[formula.id] ?? TextLabel()
                if label.superview == nil {
                    label.numberOfLines = 0
                    layer.addSubview(label)
                    labels[formula.id] = label
                }
                label.structure = formula.structure
                label.text = formula.text
                label.font = formula.font(size: layout.fontSize)
                label.textColor = ink(of: formula, at: layout.frame)
                label.frame = layout.frame
                label.isHidden = formula.id == editing?.before.id
                if let editing, label.isHidden {
                    // Room for the next character and the next line.
                    editing.view.frame = CGRect(
                        x: layout.frame.minX, y: layout.frame.minY,
                        width: formula.wrapWidth ?? layout.frame.width + layout.fontSize * 2, height: layout.frame.height + layout.fontSize * 1.5)
                }
                if formula.id == parent.selected {
                    outline.transform = .identity
                    // Turns with the structure, so that the handle stays below the finger.
                    let frame = turnedBy == nil ? layout.frame : grabbed?.formula.layout?.frame ?? layout.frame
                    outline.frame = SelectionOutline.frame(around: frame)
                    outline.canTurn = formula.structure != nil
                    outline.angle = turnedBy
                    layer.addSubview(outline)
                }
            }
            maskTexts()
        }

        /// Sticky notes lie on the texts beside them, whose layer is above theirs.
        private func maskTexts(except gone: [UUID] = []) {
            let cards = parent.cards?.filter { !gone.contains($0.id) }
            for label in labels.values {
                let covers = notes(over: label.frame, in: cards).map { layer.convert($0, to: label) }
                guard !covers.isEmpty else {
                    label.layer.mask = nil
                    continue
                }
                let mask = CAShapeLayer()
                mask.path = uncovered(label.bounds, by: covers)
                label.layer.mask = mask
            }
        }

        func canvasViewDrawingDidChange(_ canvas: PKCanvasView) {
            // What is dragged with its card only seems to be gone.
            if ghost != nil, picked?.cards.isEmpty == false { return }
            parent.drawing = canvas.drawing
            // Undo, or a conversion, may have taken the picked strokes away.
            if let picked, picked.drawing != canvas.drawing { pick([]) }
            // Not while the canvas is still reporting the stroke.
            if drawn?.lifted != nil { DispatchQueue.main.async { self.finishStroke() } }
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            parent.selected = nil
        }

        func canvasViewDidBeginUsingTool(_ canvas: PKCanvasView) {
            parent.selected = nil
            // Closes the keyboard when a text field had the focus.
            canvas.becomeFirstResponder()
            strokeBegan(on: canvas)
        }

        func canvasViewDidEndUsingTool(_ canvas: PKCanvasView) {
            strokeLifted()
        }
    }
}

/// Covers the page, or shows with a dashed line where it can be covered again.
final class TapeView: UIView {
    let tape: Tape

    init(tape: Tape) {
        self.tape = tape
        super.init(frame: tape.frame)
        isUserInteractionEnabled = false
        // Above the texts, which are added later.
        layer.zPosition = 1
        backgroundColor = tape.isHiding ? Tape.color : Tape.color.withAlphaComponent(0.12)
        let edge = CAShapeLayer()
        edge.path = UIBezierPath(rect: bounds.insetBy(dx: 1, dy: 1)).cgPath
        edge.fillColor = nil
        edge.strokeColor = Tape.edgeColor.cgColor
        edge.lineWidth = 1.5
        if !tape.isHiding { edge.lineDashPattern = [6, 4] }
        layer.addSublayer(edge)
        isAccessibilityElement = true
        accessibilityLabel = tape.isHiding ? "가림 테이프, 가려짐" : "가림 테이프, 보임"
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

/// A text on the page, or the structure that is drawn in its place.
final class TextLabel: UILabel {
    var structure: Structure? {
        // Another arrangement of the same molecule has the same text.
        didSet { if structure != oldValue { setNeedsDisplay() } }
    }

    override func drawText(in rect: CGRect) {
        guard let structure else { return super.drawText(in: rect) }
        structure.draw(in: bounds, fontSize: font.pointSize, ink: textColor)
    }
}

/// The area inside a lasso, or the box between the ends of the drag.
func lassoShape(_ points: [CGPoint], isRectangle: Bool) -> UIBezierPath {
    let path = UIBezierPath()
    guard let start = points.first, let end = points.last else { return path }
    if isRectangle {
        return UIBezierPath(rect: CGRect(
            x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y)))
    }
    path.move(to: start)
    for point in points.dropFirst() { path.addLine(to: point) }
    path.close()
    return path
}

/// Passes every touch through to the canvas, except on a text or with the text and lasso tools.
// shortcut: also takes a Pencil that starts on a text, UIKit does not tell the touch type this early
final class TextLayer: UIView {
    /// Gets the point and whether a touch is asking, not a hovering Pencil or VoiceOver.
    var takesTouch: (CGPoint, Bool) -> Bool = { _, _ in false }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        takesTouch(point, event?.type == .touches)
    }
}

/// The frame around the selected text, with a resize handle in its bottom right corner. Handwriting and structures can be turned at the left one.
final class SelectionOutline: UIView {
    static func frame(around text: CGRect) -> CGRect { text.insetBy(dx: -8, dy: -8) }

    private let turnHandle = UIImageView(image: UIImage(
        systemName: "arrow.clockwise", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)))
    var canTurn = false { didSet { turnHandle.isHidden = !canTurn } }
    private let angleLabel = UILabel(frame: CGRect(x: -10, y: -30, width: 60, height: 24))
    /// Shown above the frame while it is being turned.
    var angle: CGFloat? {
        didSet {
            angleLabel.isHidden = angle == nil
            angleLabel.text = angle.map { "\(Int(($0 * 180 / .pi).rounded()))°" }
            transform = CGAffineTransform(rotationAngle: angle ?? 0)
            angleLabel.transform = transform.inverted()
        }
    }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        isUserInteractionEnabled = false
        layer.borderWidth = 1
        layer.borderColor = UIColor.systemBlue.cgColor
        let handle = UIView(frame: CGRect(x: 31, y: 31, width: 18, height: 18))
        handle.backgroundColor = .systemBlue
        handle.layer.cornerRadius = 9
        handle.autoresizingMask = [.flexibleLeftMargin, .flexibleTopMargin]
        addSubview(handle)
        turnHandle.frame = CGRect(x: -11, y: 29, width: 22, height: 22)
        turnHandle.contentMode = .center
        turnHandle.tintColor = .white
        turnHandle.backgroundColor = .systemBlue
        turnHandle.layer.cornerRadius = 11
        turnHandle.autoresizingMask = [.flexibleRightMargin, .flexibleTopMargin]
        turnHandle.isHidden = true
        addSubview(turnHandle)
        angleLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        angleLabel.textAlignment = .center
        angleLabel.textColor = .white
        angleLabel.backgroundColor = .systemBlue
        angleLabel.layer.cornerRadius = 6
        angleLabel.clipsToBounds = true
        angleLabel.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleBottomMargin]
        angleLabel.isHidden = true
        addSubview(angleLabel)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

extension PKDrawing {
    func ink(in area: CGRect, scale: CGFloat) -> UIImage {
        var ink = UIImage()
        // Without the light trait PencilKit inverts black ink in dark mode.
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = image(from: area, scale: scale)
        }
        return ink
    }

    /// Positions of the strokes that are at least half inside the shape.
    func strokes(inside shape: UIBezierPath) -> [Int] {
        strokes.indices.filter { index in
            let stroke = strokes[index]
            guard stroke.renderBounds.intersects(shape.bounds) else { return false }
            // Without the parts that were erased.
            var points = stroke.maskedPathRanges.flatMap { range in
                stroke.path.interpolatedPoints(in: range, by: .distance(5)).map(\.location)
            }
            if points.isEmpty { points = stroke.path.map(\.location) }
            let inside = points.filter { shape.contains($0.applying(stroke.transform)) }
            return !inside.isEmpty && inside.count * 2 >= points.count
        }
    }

    /// PNG of one area on white, sized for the recognition model.
    @MainActor
    func png(of area: CGRect) -> Data {
        let scale = 1600 / max(area.width, area.height)
        let ink = readable.ink(in: area, scale: scale)
        let page = CGRect(x: 0, y: 0, width: area.width * scale, height: area.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: page.size, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(page)
            ink.draw(in: page)
        }
    }
}
