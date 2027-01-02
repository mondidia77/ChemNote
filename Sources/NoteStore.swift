import SwiftUI
import PencilKit

extension PKDrawing {
    /// Like `transformed(using:)`, but with new paths: the canvas keeps showing a stroke in its old place when only its transform changed.
    func moved(by change: CGAffineTransform) -> PKDrawing {
        PKDrawing(strokes: transformed(using: change).strokes.map { stroke in
            PKStroke(
                ink: stroke.ink, path: PKStrokePath(controlPoints: Array(stroke.path), creationDate: stroke.path.creationDate),
                transform: stroke.transform, mask: stroke.mask, randomSeed: stroke.randomSeed)
        })
    }
}

/// A molecule as it is drawn, with the places of its atoms measured in bonds.
struct Structure: Codable, Equatable {
    struct Atom: Codable, Equatable {
        var x, y: CGFloat
        var label: String
        var charge, hydrogens, bonds: Int
        var hasTooManyBonds: Bool
    }

    struct Bond: Codable, Equatable {
        var from, to, order: Int
        /// On which side the second line of a double bond is, 0 outside of rings.
        var side: CGFloat
        /// 1 towards the reader, -1 away, starting at `from`.
        var wedge: Int
    }

    var atoms: [Atom]
    var bonds: [Bond]
    var smiles: String
    /// Keeps everything that the chemistry library needs to change it.
    var molfile: String

    /// Nothing drawn yet.
    static let empty = Structure(atoms: [], bonds: [], smiles: "", molfile: "")

    /// Only for showing it while it is being turned. The molfile stays as it was.
    func turned(by angle: CGFloat) -> Structure {
        var new = self
        for index in atoms.indices {
            let (x, y) = (atoms[index].x, atoms[index].y)
            new.atoms[index].x = x * cos(angle) - y * sin(angle)
            new.atoms[index].y = x * sin(angle) + y * cos(angle)
        }
        return new
    }

    /// The direction of the first bond, to make it level again while turning.
    var slant: CGFloat {
        guard let bond = bonds.first else { return 0 }
        return atan2(atoms[bond.to].y - atoms[bond.from].y, atoms[bond.to].x - atoms[bond.from].x)
    }

    enum Side { case left, right, above, below }

    /// Where the hydrogens of an atom are written: where no bond is, such as in HO–.
    func hydrogenSide(of index: Int) -> Side {
        let atom = atoms[index]
        let others = bonds.compactMap { $0.from == index ? atoms[$0.to] : $0.to == index ? atoms[$0.from] : nil }
        let taken = others.map { other -> Side in
            let (x, y) = (other.x - atom.x, other.y - atom.y)
            // Bonds to the lower right also run through letters on the right.
            return abs(x) > abs(y) * 1.01 ? (x > 0 ? .right : .left) : (y > 0 ? .below : .above)
        }
        let isFlipped = others.reduce(0) { $0 + $1.x - atom.x } > 0.1
        let isBelow = others.reduce(0) { $0 + $1.y - atom.y } < -0.1
        let sides: [Side] = (isFlipped ? [.left, .right] : [.right, .left]) + (isBelow ? [.below, .above] : [.above, .below])
        return sides.first { !taken.contains($0) } ?? sides[0]
    }

    /// The first and last line of the drawing, in letters. Hydrogens above or below an atom need a line of their own.
    private var lines: (top: CGFloat, bottom: CGFloat) {
        let ends = atoms.indices.map { index -> (top: CGFloat, bottom: CGFloat) in
            let atom = atoms[index], y = atom.y * 2
            // Carbon with several bonds is only a corner.
            let isWritten = atom.hydrogens > 0 && (atom.label != "C" || atom.charge != 0)
            let side = isWritten ? hydrogenSide(of: index) : .right
            return (y - (side == .above ? 1 : 0), y + (side == .below ? 1 : 0))
        }
        return (ends.map(\.top).min() ?? 0, ends.map(\.bottom).max() ?? 0)
    }

    /// Where the atoms are in a drawing with letters of this size.
    func points(fontSize: CGFloat) -> [CGPoint] {
        let (left, top) = (atoms.map(\.x).min() ?? 0, lines.top)
        return atoms.map { CGPoint(x: (($0.x - left) * 2 + 2) * fontSize, y: ($0.y * 2 - top + 0.8) * fontSize) }
    }

    func size(fontSize: CGFloat) -> CGSize {
        let (points, lines) = (self.points(fontSize: fontSize), self.lines)
        return CGSize(width: (points.map(\.x).max() ?? 0) + 2 * fontSize, height: (lines.bottom - lines.top + 1.6) * fontSize)
    }
}

/// The result of one conversion, one line of text per handwritten line.
struct Formula: Codable, Equatable, Identifiable {
    var id = UUID()
    var text: String
    /// Where the handwriting was. Nil for typed texts and in notes saved before replacing existed.
    var area: CGRect?
    /// When each converted stroke was drawn, so that others in the same area stay. Nil in older notes.
    var strokes: [Date]?
    /// The handwriting this text replaced on the page. Nil while the handwriting is still there, empty for typed texts.
    var ink: PKDrawing?
    /// Set once the user moves or resizes the text. Until then both follow `area`.
    var origin: CGPoint?
    var fontSize: CGFloat?
    /// PostScript name of the chosen font, or nil for the system font.
    var fontName: String?
    /// Where typed text starts a new line. Converted text keeps the lines of the handwriting.
    var wrapWidth: CGFloat?
    /// Converted as a sentence, so there is no formula to check.
    var isSentence: Bool?
    /// Drawn instead of the text, which is its SMILES.
    var structure: Structure?
    /// Nil for black.
    var color: Int?

    /// A typed text that was left empty, which nobody could see or find.
    var isBlankTyping: Bool { ink != nil && area == nil && text.allSatisfy(\.isWhitespace) }

    func font(size: CGFloat) -> UIFont {
        fontName.flatMap { UIFont(name: $0, size: size) } ?? .systemFont(ofSize: size)
    }

    /// Where the text sits on the page and how large it is, or nil while the handwriting is shown.
    var layout: (frame: CGRect, fontSize: CGFloat)? {
        guard ink != nil, let area = area ?? origin.map({ CGRect(origin: $0, size: .zero) }) else { return nil }
        func measure(_ size: CGFloat) -> CGSize {
            if let structure { return structure.size(fontSize: size) }
            let string = (text.isEmpty ? " " : text) as NSString
            let bounds = wrapWidth.map {
                string.boundingRect(
                    with: CGSize(width: $0, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin,
                    attributes: [.font: font(size: size)], context: nil).size
            } ?? string.size(withAttributes: [.font: font(size: size)])
            return CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
        }
        var size = fontSize ?? 0
        if fontSize == nil {
            // Sized like the handwriting it replaces, smaller when the line is too wide.
            let lines = CGFloat(text.components(separatedBy: "\n").count)
            size = min(max(area.height / lines * 0.6, 14), 48)
            let width = measure(size).width
            if width > area.width { size = max(size * area.width / width, 12) }
        }
        let fitted = measure(size)
        let corner = origin ?? CGPoint(x: area.minX, y: area.midY - fitted.height / 2)
        return (CGRect(origin: corner, size: fitted), size)
    }

    /// Moves and resizes it together with other things. `scale` is how much the transform enlarges.
    mutating func transformText(by transform: CGAffineTransform, scale: CGFloat) {
        guard let corner = layout?.frame.origin else { return }
        scaleText(by: scale)
        origin = corner.applying(transform)
    }

    /// A text of its own at the same place, without the handwriting that the first one can bring back.
    var copy: Formula? {
        guard let layout else { return nil }
        return Formula(
            text: text, ink: PKDrawing(), origin: layout.frame.origin, fontSize: layout.fontSize, fontName: fontName,
            wrapWidth: wrapWidth, structure: structure, color: color)
    }

    mutating func moveText(by distance: CGSize, on page: CGSize) {
        guard let frame = layout?.frame else { return }
        // Keeps a corner of the text on the page, so it can always be grabbed again.
        origin = CGPoint(
            x: min(max(frame.minX + distance.width, 0), page.width - 40),
            y: min(max(frame.minY + distance.height, 0), page.height - 40)
        )
    }

    /// Shows the turned structure, around the same middle.
    mutating func turn(to turned: Structure, on page: CGSize) {
        guard let frame = layout?.frame else { return }
        structure = turned
        let size = layout?.frame.size ?? frame.size
        origin = CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2)
        moveText(by: .zero, on: page)
    }

    /// Resizes from the top left corner.
    mutating func scaleText(by factor: CGFloat) {
        guard let layout else { return }
        origin = layout.frame.origin
        let size = min(max(layout.fontSize * factor, 8), 200)
        fontSize = size
        // Keeps the line breaks.
        wrapWidth = wrapWidth.map { $0 * size / layout.fontSize }
    }
}

/// Covers a part of the page, to remember what is below.
struct Tape: Codable, Equatable, Identifiable {
    var id = UUID()
    var frame: CGRect
    var isHiding = true
}

/// A graph of functions of x.
struct Graph: Codable, Equatable {
    /// One function per line, as the user wrote it.
    var formulas: String
    var minX = -5.0
    var maxX = 5.0
    var minY = -5.0
    var maxY = 5.0
}

/// A sticky note, a picture or a graph. It lies on the paper, below everything that is written.
struct Card: Codable, Equatable, Identifiable {
    var id = UUID()
    var frame: CGRect
    /// Of a sticky note.
    var color: Int?
    /// Names the file of a picture, which copies share.
    var photo: UUID?
    var graph: Graph?
    /// What was written on a folded sticky note. Nil while it is open.
    var ink: PKDrawing?
    var texts: [Formula]?
    /// What it covers on the page. Kept apart, because all other ink is above the cards.
    var inkBelow: PKDrawing?
    var textsBelow: [Formula]?

    static let foldedSize: CGFloat = 44

    var isFolded: Bool { ink != nil }

    /// What can be seen of it. Folded it is a small square in its corner.
    var shown: CGRect {
        isFolded ? CGRect(origin: frame.origin, size: CGSize(width: Self.foldedSize, height: Self.foldedSize)) : frame
    }

    /// With what was folded into it and what is below it.
    mutating func transform(by transform: CGAffineTransform, scale: CGFloat) {
        frame = frame.applying(transform)
        ink = ink?.moved(by: transform)
        inkBelow = inkBelow?.moved(by: transform)
        for index in (texts ?? []).indices { texts?[index].transformText(by: transform, scale: scale) }
        for index in (textsBelow ?? []).indices { textsBelow?[index].transformText(by: transform, scale: scale) }
    }

    /// One of its own, with new texts in it when it is folded.
    var copy: Card {
        Card(frame: frame, color: color, photo: photo, graph: graph, ink: ink, texts: texts?.compactMap(\.copy))
    }

    /// Outside of the notes, like their PDFs.
    static func photoURL(_ id: UUID) -> URL { .documentsDirectory.appending(path: "\(id.uuidString).photo") }
}

/// What is on the pages, with the cards that carry some of it and cover some of it.
struct Sheet {
    var drawing: PKDrawing
    var formulas: [Formula]
    var cards: [Card]

    /// What was written on these cards: the positions of the strokes, and the texts.
    func contents(of ids: [UUID]) -> (strokes: [Int], texts: [UUID]) {
        func isOn(_ area: CGRect) -> Bool {
            let middle = CGPoint(x: area.midX, y: area.midY)
            // Only the topmost card at that place.
            return cards.last { !$0.isFolded && $0.frame.contains(middle) }.map { ids.contains($0.id) } == true
        }
        let strokes = drawing.strokes
        return (
            strokes.indices.filter { isOn(strokes[$0].renderBounds) },
            formulas.filter { $0.layout.map { isOn($0.frame) } == true }.map(\.id))
    }

    /// Brings back what the card covers, before it is moved, folded or removed.
    mutating func lift(_ id: UUID) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        // Below everything that was written later.
        if let ink = cards[index].inkBelow { drawing = ink.appending(drawing) }
        formulas = (cards[index].textsBelow ?? []) + formulas
        (cards[index].inkBelow, cards[index].textsBelow) = (nil, nil)
    }

    /// Puts the card on everything that is at its place now.
    mutating func lay(_ id: UUID) {
        guard let index = cards.firstIndex(where: { $0.id == id }), !cards[index].isFolded else { return }
        let frame = cards[index].frame
        // A picture goes below the sticky notes, and leaves what is written on them.
        let own: (strokes: [Int], texts: [UUID]) = cards[index].color == nil ? contents(of: cards.filter { $0.color != nil }.map(\.id)) : ([], [])
        let isCovered = drawing.strokes.enumerated().map { $1.crosses(frame) && !own.strokes.contains($0) }
        if isCovered.contains(true) {
            let strokes = Array(zip(drawing.strokes, isCovered))
            cards[index].inkBelow = PKDrawing(strokes: strokes.filter(\.1).map(\.0))
            drawing = PKDrawing(strokes: strokes.filter { !$0.1 }.map(\.0))
        }
        let texts = formulas.filter { text in
            !own.texts.contains(text.id) && text.layout.map { frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) } == true
        }
        if !texts.isEmpty {
            cards[index].textsBelow = texts
            formulas.removeAll { text in texts.contains { $0.id == text.id } }
        }
    }

    /// Folds a sticky note with what is written on it, or opens it again.
    mutating func fold(_ id: UUID) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        if let ink = cards[index].ink {
            let texts = cards[index].texts ?? []
            (cards[index].ink, cards[index].texts) = (nil, nil)
            lay(id)
            drawing = drawing.appending(ink)
            formulas += texts
        } else {
            let (strokes, texts) = contents(of: [id])
            let isOwn = Set(strokes)
            cards[index].ink = PKDrawing(strokes: strokes.map { drawing.strokes[$0] })
            cards[index].texts = formulas.filter { texts.contains($0.id) }
            drawing = PKDrawing(strokes: drawing.strokes.enumerated().filter { !isOwn.contains($0.offset) }.map(\.element))
            formulas.removeAll { texts.contains($0.id) }
            lift(id)
        }
    }

    /// Takes the cards off, and gives back what they covered.
    mutating func remove(_ ids: [UUID]) {
        ids.forEach { lift($0) }
        cards.removeAll { ids.contains($0.id) }
    }
}

extension PKStroke {
    func crosses(_ frame: CGRect) -> Bool {
        renderBounds.intersects(frame) && path.interpolatedPoints(by: .distance(5)).contains { frame.contains($0.location.applying(transform)) }
    }
}

/// The single long page of notes made before there were pages.
let notePageSize = CGSize(width: 1400, height: 4000)

struct Note: Codable, Equatable, Identifiable {
    var id = UUID()
    var created = Date()
    var title = "새 노트"
    var drawing = PKDrawing()
    var formulas: [Formula] = []
    /// Size of the imported PDF behind the page, or nil for a blank note.
    var pdfSize: CGSize?

    /// Nil for a PDF and for notes made before there were pages.
    var pageCount: Int?
    var paper: Paper?
    /// Nil for white.
    var paperColor: Int?
    /// The page of the PDF at each position, or nil while they are in the order of the file.
    /// Below 0 it is an empty page, as large as the page `~number` of the file.
    var pdfOrder: [Int]?
    /// Of the empty pages that were added to a PDF, by position. Nil while all of them are white.
    var pageStyles: [PageStyle?]?
    /// Nil outside of all folders.
    var folder: UUID?
    /// Nil in notes made before there were tapes.
    var tapes: [Tape]?
    /// Nil in notes made before there were sticky notes, pictures and graphs.
    var cards: [Card]?

    var size: CGSize {
        if let pdfSize { return pdfSize }
        guard let pageCount else { return notePageSize }
        return CGSize(
            width: notePageSize.width, height: CGFloat(pageCount) * (Paper.pageHeight + Paper.gap) - Paper.gap)
    }

    /// Whether an empty page was added to the PDF at this position.
    func isAdded(page: Int) -> Bool { pdfSize != nil && pdfOrder?.indices.contains(page) == true && pdfOrder![page] < 0 }

    /// The pages of a PDF have their own look.
    func style(of page: Int) -> PageStyle {
        guard pdfSize != nil else { return PageStyle(paper: paper ?? .plain, color: paperColor ?? Paper.white) }
        return pageStyles.flatMap { $0.indices.contains(page) ? $0[page] : nil } ?? PageStyle()
    }

    func isDark(page: Int) -> Bool { Paper.isDark(style(of: page).color) }

    /// The page with the space below it. Without a PDF all pages look the same.
    func area(of page: Int) -> CGRect {
        guard pdfSize != nil else { return .infinite }
        var area = pageFrames[page]
        area.size.height += Paper.gap
        return area
    }

    /// Where the writing lies on dark paper.
    var darkAreas: [CGRect] {
        (pdfSize == nil ? 0..<1 : (pageStyles ?? []).indices).filter { isDark(page: $0) }.map { area(of: $0) }
    }

    var pageFrames: [CGRect] {
        guard let pageCount else {
            let frames = pdfSize == nil ? nil : PDFPages.frames(of: pdfURL, order: pdfOrder)
            return frames ?? [CGRect(origin: .zero, size: size)]
        }
        return (0..<pageCount).map {
            CGRect(x: 0, y: CGFloat($0) * (Paper.pageHeight + Paper.gap), width: size.width, height: Paper.pageHeight)
        }
    }

    /// Moves the pages with everything on them. `order` holds the old position of the page at each new position.
    /// Pages that are not in it are deleted with everything on them.
    mutating func arrangePages(_ order: [Int]) {
        let frames = pageFrames
        let kept = Set(order)
        guard !order.isEmpty, kept.count == order.count, kept.isSubset(of: frames.indices) else { return }
        var shifts = [CGFloat](repeating: 0, count: frames.count)
        var top: CGFloat = 0
        for page in order {
            shifts[page] = top - frames[page].minY
            top += frames[page].height + Paper.gap
        }
        func page(at y: CGFloat) -> Int { frames.lastIndex { $0.minY <= y } ?? 0 }
        func down(_ distance: CGFloat) -> CGAffineTransform { CGAffineTransform(translationX: 0, y: distance) }

        if kept.count < frames.count || shifts.contains(where: { $0 != 0 }) {
            let strokes = Dictionary(grouping: drawing.strokes) { page(at: $0.renderBounds.midY) }
            drawing = PKDrawing(strokes: strokes.sorted { $0.key < $1.key }.flatMap { page, strokes in
                // Making new strokes is slow.
                !kept.contains(page) ? [] : shifts[page] == 0 ? strokes : Array(PKDrawing(strokes: strokes).moved(by: down(shifts[page])).strokes)
            })
        }
        formulas.removeAll { formula in
            guard let place = formula.layout?.frame ?? formula.area else { return false }
            return !kept.contains(page(at: place.midY))
        }
        for index in formulas.indices {
            // A text can be on another page than the handwriting it came from.
            if let origin = formulas[index].origin, let frame = formulas[index].layout?.frame {
                formulas[index].origin = CGPoint(x: origin.x, y: origin.y + shifts[page(at: frame.midY)])
            }
            if let area = formulas[index].area {
                let old = page(at: area.midY)
                // Handwriting from a deleted page goes where its text is.
                let distance = kept.contains(old) ? shifts[old] : (formulas[index].origin?.y ?? 0) - area.minY
                formulas[index].area = area.offsetBy(dx: 0, dy: distance)
                formulas[index].ink = formulas[index].ink?.transformed(using: down(distance))
            }
        }
        tapes = tapes?.filter { kept.contains(page(at: $0.frame.midY)) }.map { tape in
            var tape = tape
            tape.frame.origin.y += shifts[page(at: tape.frame.midY)]
            return tape
        }
        cards = cards?.filter { kept.contains(page(at: $0.shown.midY)) }.map { card in
            var card = card
            card.transform(by: down(shifts[page(at: card.shown.midY)]), scale: 1)
            return card
        }
        if pdfSize != nil {
            let old = pdfOrder ?? Array(frames.indices)
            pdfOrder = order.map { old[$0] }
            if let styles = pageStyles { pageStyles = order.map { styles.indices.contains($0) ? styles[$0] : nil } }
            pdfSize = CGSize(width: notePageSize.width, height: top - Paper.gap)
        } else if pageCount != nil {
            pageCount = order.count
        }
    }

    /// Notes made before there were pages stay one long page.
    var canAddPages: Bool { pageCount != nil || pdfSize != nil }

    /// Adds an empty page at a position. What comes after it moves down.
    mutating func insertPage(at position: Int) {
        let count = pageFrames.count
        guard canAddPages, (0...count).contains(position) else { return }
        if let pageCount {
            self.pageCount = pageCount + 1
        } else {
            var order = pdfOrder ?? Array(0..<count)
            let neighbor = order[max(position - 1, 0)]
            order.append(neighbor < 0 ? neighbor : ~neighbor)
            pdfOrder = order
        }
        arrangePages(Array(0..<position) + [count] + Array(position..<count))
    }

    mutating func removeLastPage() {
        guard canRemoveLastPage else { return }
        arrangePages(Array(pageFrames.indices.dropLast()))
    }

    /// Whether there is nothing on the page, neither written nor from the PDF.
    func isEmpty(page: Int) -> Bool {
        guard pdfSize == nil || (pdfOrder?[page] ?? 0) < 0 else { return false }
        let frame = pageFrames[page]
        return !drawing.strokes.contains { $0.renderBounds.intersects(frame) }
            && !formulas.contains { $0.layout?.frame.intersects(frame) == true || $0.area?.intersects(frame) == true }
            && !(tapes ?? []).contains { $0.frame.intersects(frame) }
            && !(cards ?? []).contains { $0.shown.intersects(frame) }
    }

    /// Only an empty page can be removed, so nothing written is lost.
    var canRemoveLastPage: Bool {
        let count = pageFrames.count
        return count > 1 && isEmpty(page: count - 1)
    }

    /// Kept outside the JSON file, which is rewritten after every stroke.
    var pdfURL: URL { .documentsDirectory.appending(path: "\(id.uuidString).pdf") }

    /// The handwriting as it was read for the search. The system may delete it.
    var linesURL: URL { .cachesDirectory.appending(path: "\(id.uuidString).lines") }

    /// Swaps the handwriting for the text. The strokes are kept so they can be restored.
    mutating func placeText(_ id: UUID) {
        guard let index = formulas.firstIndex(where: { $0.id == id }),
              formulas[index].ink == nil, let area = formulas[index].area else { return }
        // Judged by the middle, so a neighbour that only touches the edge stays.
        let times = formulas[index].strokes
        let isInside = { (stroke: PKStroke) -> Bool in
            guard area.contains(CGPoint(x: stroke.renderBounds.midX, y: stroke.renderBounds.midY)) else { return false }
            guard let times else { return true }
            return times.contains { abs($0.timeIntervalSince(stroke.path.creationDate)) < 0.001 }
        }
        formulas[index].ink = PKDrawing(strokes: drawing.strokes.filter(isInside))
        drawing.strokes.removeAll(where: isInside)
    }

    mutating func restoreInk(_ id: UUID) {
        guard let index = formulas.firstIndex(where: { $0.id == id }),
              let ink = formulas[index].ink else { return }
        drawing.append(ink)
        formulas[index].ink = nil
        formulas[index].origin = nil
        formulas[index].fontSize = nil
    }
}

struct Folder: Codable, Identifiable {
    var id = UUID()
    var name: String
}

/// One JSON file per note in Documents. Used from the main thread only.
@Observable
final class NoteStore {
    var notes: [Note] = []
    private(set) var folders: [Folder] = []
    var error: String?

    init() {
        #if DEBUG
        // Lets the UI test start with a prepared note, and without the tools that the test before it chose.
        if !Set(ProcessInfo.processInfo.environment.keys).isDisjoint(with: ["NOTE_JSON", "NOTE_PDF"]) {
            for key in ["tools", "optionsSide", "paperColor"] { UserDefaults.standard.removeObject(forKey: key) }
        }
        if let json = ProcessInfo.processInfo.environment["NOTE_JSON"],
           let note = try? JSONDecoder().decode(Note.self, from: Data(json.utf8)) {
            notes = [note]
            return
        }
        if let pdf = ProcessInfo.processInfo.environment["NOTE_PDF"].flatMap({ Data(base64Encoded: $0) }) {
            let file = URL.temporaryDirectory.appending(path: "Sample.pdf")
            try? pdf.write(to: file)
            _ = importPDF(file)
            return
        }
        #endif
        let files = (try? FileManager.default.contentsOfDirectory(
            at: .documentsDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            do {
                notes.append(try JSONDecoder().decode(Note.self, from: Data(contentsOf: file)))
            } catch {
                // The unreadable file stays on disk untouched.
                self.error = "\(file.lastPathComponent) 파일을 열 수 없습니다. \(error.localizedDescription)"
            }
        }
        notes.sort { $0.created > $1.created }
        // A note that could not be read may still need its pictures.
        if error == nil { removeUnusedPhotos() }
        // Without this file every note is shown outside of the folders.
        if let data = try? Data(contentsOf: Self.foldersURL) {
            do {
                folders = try PropertyListDecoder().decode([Folder].self, from: data)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// A picture that is taken off a page keeps its file until now, because undo can bring it back.
    private func removeUnusedPhotos() {
        let used = Set(notes.flatMap { $0.cards ?? [] }.compactMap(\.photo).map { Card.photoURL($0).lastPathComponent })
        let files = (try? FileManager.default.contentsOfDirectory(at: .documentsDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "photo" && !used.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // Not a JSON file, those are notes.
    private static let foldersURL = URL.documentsDirectory.appending(path: "Folders.plist")

    /// Adds the folder or replaces the one with the same id.
    func save(_ folder: Folder) {
        var new = folders
        if let index = new.firstIndex(where: { $0.id == folder.id }) { new[index] = folder } else { new.append(folder) }
        saveFolders(new)
    }

    /// The notes in the folder stay and are shown outside of the folders again.
    func delete(_ folder: Folder) {
        saveFolders(folders.filter { $0.id != folder.id })
    }

    private func saveFolders(_ new: [Folder]) {
        do {
            try PropertyListEncoder().encode(new).write(to: Self.foldersURL, options: .atomic)
            folders = new
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The notes in a folder, or for nil those in none that exists.
    func notes(in folder: UUID?) -> [Note] {
        notes.filter { note in folders.first { $0.id == note.folder }?.id == folder }
    }

    func add(_ paper: Paper = .plain, color: Int? = nil, in folder: UUID? = nil) -> UUID {
        let note = Note(pageCount: 1, paper: paper, paperColor: color, folder: folder)
        notes.insert(note, at: 0)
        save(note)
        return note.id
    }

    /// Makes a new note with the PDF as its background. Returns nil and sets `error` when it cannot be read.
    func importPDF(_ file: URL, in folder: UUID? = nil) -> UUID? {
        // Files picked outside the app can only be read between these calls.
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        var note = Note(title: file.deletingPathExtension().lastPathComponent, folder: folder)
        do {
            try FileManager.default.copyItem(at: file, to: note.pdfURL)
        } catch {
            self.error = error.localizedDescription
            return nil
        }
        guard let pages = PDFPages(url: note.pdfURL) else {
            try? FileManager.default.removeItem(at: note.pdfURL)
            error = "PDF를 열 수 없습니다. 파일이 손상되었거나 암호가 걸려 있습니다."
            return nil
        }
        note.pdfSize = pages.size
        notes.insert(note, at: 0)
        save(note)
        return note.id
    }

    func delete(_ note: Note) {
        do {
            try FileManager.default.removeItem(at: url(note))
            if note.pdfSize != nil {
                try? FileManager.default.removeItem(at: note.pdfURL)
                try? FileManager.default.removeItem(at: PDFPages.wordsURL(for: note.pdfURL))
            }
            try? FileManager.default.removeItem(at: note.linesURL)
            notes.removeAll { $0.id == note.id }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Everything that is saved of a note, with the note itself last.
    func files(of note: Note) -> [URL] {
        (note.pdfSize == nil ? [] : [note.pdfURL]) + (note.cards ?? []).compactMap(\.photo).map(Card.photoURL) + [url(note)]
    }

    /// Adds a note from a backup.
    func restore(_ note: Note, from data: Data) throws {
        let file = url(note)
        // It is not among the notes, so it could not be read. It is kept beside the good one.
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.moveItem(at: file, to: file.appendingPathExtension("unreadable-\(UUID().uuidString)"))
        }
        try data.write(to: file, options: .atomic)
        notes.append(note)
        notes.sort { $0.created > $1.created }
    }

    /// Looks the note up by id, so a late write to a deleted note is ignored.
    func binding(for note: Note) -> Binding<Note> {
        Binding(
            get: { self.notes.first { $0.id == note.id } ?? note },
            set: { new in
                guard let index = self.notes.firstIndex(where: { $0.id == new.id }) else { return }
                self.notes[index] = new
                self.save(new)
            }
        )
    }

    // shortcut: rewrites the whole note after every stroke, debounce if long notes start to lag
    private func save(_ note: Note) {
        do {
            try JSONEncoder().encode(note).write(to: url(note), options: .atomic)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func url(_ note: Note) -> URL {
        .documentsDirectory.appending(path: "\(note.id.uuidString).json")
    }
}
