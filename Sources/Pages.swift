import PencilKit
import SwiftUI

extension Tape {
    static let color = UIColor(red: 0.98, green: 0.80, blue: 0.45, alpha: 1)
    static let edgeColor = UIColor(red: 0.80, green: 0.58, blue: 0.20, alpha: 1)
}

extension Formula {
    var inkColor: UIColor { color.map { UIColor(Color(hex: $0)) } ?? .black }

    /// Without a color of its own it is white on dark paper.
    func inkColor(onDark: Bool) -> UIColor { onDark && color ?? 0 == 0 ? .white : inkColor }

    /// Draws the text at its place on the page.
    func draw(onDark: Bool = false) {
        guard let layout else { return }
        let inkColor = self.inkColor(onDark: onDark)
        if let structure { return structure.draw(in: layout.frame, fontSize: layout.fontSize, ink: inkColor) }
        (text as NSString).draw(
            with: layout.frame, options: .usesLineFragmentOrigin,
            attributes: [.font: font(size: layout.fontSize), .foregroundColor: inkColor], context: nil)
    }
}

extension PKDrawing {
    /// With black ink in white on dark paper, or white ink in black on light paper, but not what lies on one of the cards.
    func inked(onDark: Bool, except cards: [Card]? = nil, in area: CGRect = .infinite) -> PKDrawing {
        let (old, new) = onDark ? (0x000000, 0xFFFFFF) : (0xFFFFFF, 0x000000)
        var (all, hasChanged) = (strokes, false)
        for index in all.indices where all[index].ink.inkType != .marker && Color(all[index].ink.color).hex == old {
            guard lies(all[index].renderBounds, in: [area]), !liesOnCard(all[index].renderBounds, in: cards) else { continue }
            all[index] = all[index].painted(new)
            hasChanged = true
        }
        return hasChanged ? PKDrawing(strokes: all) : self
    }

    /// With light ink in black, to be read on white.
    var readable: PKDrawing {
        PKDrawing(strokes: strokes.map { stroke in
            let color = Color(stroke.ink.color).hex
            let isLight = [color >> 16, color >> 8, color].allSatisfy { $0 & 0xFF > 0xB0 }
            return stroke.ink.inkType != .marker && isLight ? stroke.painted(0) : stroke
        })
    }
}

extension Note {
    /// Changes the paper. Writing in black would not be seen on dark paper, so it becomes white there, and black again on light paper.
    /// Of a PDF only the added page at the position changes, otherwise all pages.
    mutating func setPaper(_ paper: Paper, color: Int, page: Int = 0) {
        let wasDark = isDark(page: page)
        if pdfSize == nil {
            self.paper = paper
            paperColor = color == Paper.white ? nil : color
        } else {
            guard isAdded(page: page) else { return }
            var styles = pageStyles ?? []
            while styles.count <= page { styles.append(nil) }
            styles[page] = PageStyle(paper: paper, color: color)
            pageStyles = styles
        }
        guard isDark(page: page) != wasDark else { return }
        let (nowDark, old, area) = (!wasDark, cards, area(of: page))
        func change(_ text: inout Formula) {
            text.ink = text.ink?.inked(onDark: nowDark)
            if !nowDark, text.color == 0xFFFFFF { text.color = nil }
        }
        drawing = drawing.inked(onDark: nowDark, except: old, in: area)
        for index in formulas.indices where formulas[index].layout.map({ lies($0.frame, in: [area]) && !liesOnCard($0.frame, in: old) }) == true { change(&formulas[index]) }
        for index in old?.indices ?? 0..<0 where lies(old![index].frame, in: [area]) {
            cards?[index].inkBelow = old?[index].inkBelow?.inked(onDark: nowDark)
            guard var texts = old?[index].textsBelow else { continue }
            for text in texts.indices { change(&texts[text]) }
            cards?[index].textsBelow = texts
        }
    }

    /// Draws a page or a part of the note as it looks in the editor, with its corner at the origin of the current context.
    private func draw(_ frame: CGRect, of pdf: PDFPages?, in context: CGContext, inkScale: CGFloat) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: -frame.minX, y: -frame.minY)
        context.clip(to: frame)
        if let pdf {
            pdf.draw(frame, in: context)
        } else {
            (paper ?? .plain).draw(frame, in: context, size: size, pageCount: pageCount ?? 1, color: paperColor ?? Paper.white)
        }
        drawWriting(frame, in: context, inkScale: inkScale)
    }

    /// Draws the cards, handwriting, texts and tapes in a part of the note. The context must be the current one and have the origin of the note.
    func drawWriting(_ frame: CGRect, in context: CGContext, inkScale: CGFloat) {
        let dark = darkAreas
        for card in cards ?? [] where !card.isFolded { card.drawOnPage(in: frame, scale: inkScale, onDark: lies(card.frame, in: dark)) }
        if drawing.strokes.contains(where: { $0.renderBounds.intersects(frame) }) {
            drawing.ink(in: frame, scale: inkScale).draw(in: frame)
        }
        for formula in formulas {
            guard let layout = formula.layout, layout.frame.intersects(frame) else { continue }
            context.saveGState()
            context.addPath(uncovered(frame, by: notes(over: layout.frame, in: cards)))
            context.clip()
            formula.draw(onDark: lies(layout.frame, in: dark) && !liesOnCard(layout.frame, in: cards))
            context.restoreGState()
        }
        for card in cards ?? [] where card.isFolded { card.drawOnPage(in: frame, scale: inkScale, onDark: lies(card.frame, in: dark)) }
        context.setFillColor(Tape.color.cgColor)
        for tape in tapes ?? [] where tape.isHiding { context.fill(tape.frame) }
    }

    private var pdf: PDFPages? { pdfSize == nil ? nil : PDFPages(url: pdfURL, order: pdfOrder, styles: pageStyles) }

    /// The empty pages of a note without a PDF, for the reader. Written once for each kind and number of pages.
    func paperPDF() throws -> URL {
        let empty = Note(
            title: "Paper \((paper ?? .plain).rawValue) \(paperColor ?? Paper.white) \(pageCount ?? 0)", pageCount: pageCount, paper: paper, paperColor: paperColor)
        let file = URL.temporaryDirectory.appending(path: "\(empty.title).pdf")
        return try FileManager.default.fileExists(atPath: file.path) ? file : empty.writePDF()
    }

    /// A small picture of a page. Of a very long page only the top.
    func thumbnail(of page: Int) -> UIImage? { thumbnail(of: page, in: pdf) }

    fileprivate func thumbnail(of page: Int, in pdf: PDFPages?) -> UIImage? {
        let frames = pageFrames
        guard frames.indices.contains(page) else { return nil }
        var frame = frames[page]
        frame.size.height = min(frame.height, Paper.pageHeight)
        return picture(of: frame, in: pdf, scale: 400 / frame.width)
    }

    /// A sharp picture of any part of the note.
    func capture(_ area: CGRect) -> UIImage {
        picture(of: area, in: pdf, scale: min(3, 4000 / max(area.width, area.height)))
    }

    private func picture(of frame: CGRect, in pdf: PDFPages?, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: frame.width * scale, height: frame.height * scale)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            // Also between the pages.
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.cgContext.scaleBy(x: scale, y: scale)
            draw(frame, of: pdf, in: context.cgContext, inkScale: scale)
        }
    }

    /// Writes the note to a temporary file named after its title. Paper, PDF and texts stay sharp, ink becomes a picture.
    func writePDF() throws -> URL {
        // File names can have 255 bytes, a Korean letter takes 3.
        let name = title.components(separatedBy: CharacterSet(charactersIn: "/:\n")).joined(separator: "-").prefix(80)
        let file = URL.temporaryDirectory.appending(path: "\(name.isEmpty ? "노트" : name).pdf")
        // As wide as A4.
        let scale = 595 / notePageSize.width
        let pdf = self.pdf
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).writePDF(to: file) { context in
            for frame in pageFrames {
                autoreleasepool {
                    let page = CGRect(x: 0, y: 0, width: frame.width * scale, height: frame.height * scale)
                    context.beginPage(withBounds: page, pageInfo: [:])
                    context.cgContext.scaleBy(x: scale, y: scale)
                    draw(frame, of: pdf, in: context.cgContext, inkScale: 2)
                }
            }
        }
        return file
    }
}

/// Made only once the user has chosen where to send it.
struct NotePDF: Transferable {
    let note: Note

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pdf) { SentTransferredFile(try $0.note.writePDF()) }
    }
}

/// Draws the pictures of the pages one after the other, each only once, so that the screen stays smooth.
actor Thumbnails {
    private let note: Note
    private lazy var pdf = note.pdfSize == nil ? nil : PDFPages(url: note.pdfURL, order: note.pdfOrder, styles: note.pageStyles)
    private var images: [Int: UIImage] = [:]

    init(note: Note) {
        self.note = note
    }

    func image(of page: Int) -> UIImage? {
        // Nothing for a page that was scrolled away meanwhile.
        if images[page] == nil, !Task.isCancelled { images[page] = note.thumbnail(of: page, in: pdf) }
        return images[page]
    }
}

struct PageThumbnail: View {
    let thumbnails: Thumbnails
    let page: Int
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .border(Color(.systemGray4))
                    .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
            }
        }
        .accessibilityHidden(true)
        .task { image = await thumbnails.image(of: page) }
    }
}

/// The pages of a note, to jump to one, to change their order or to delete some.
struct PagesView: View {
    /// Gets the old position of the page at each new position, without those that were deleted.
    let onArrange: ([Int]) -> Void
    let onOpen: (Int) -> Void
    /// The note as it was when the list opened.
    @State private var note: Note
    @State private var thumbnails: Thumbnails
    /// A page that is not empty, until the user confirms.
    @State private var deleting: Int?
    /// The pages as they are listed, and as the note has them.
    @State private var order: [Int]
    @State private var arranged: [Int]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    init(note: Note, onArrange: @escaping ([Int]) -> Void, onOpen: @escaping (Int) -> Void) {
        self.onArrange = onArrange
        self.onOpen = onOpen
        _note = State(initialValue: note)
        _thumbnails = State(initialValue: Thumbnails(note: note))
        _order = State(initialValue: Array(note.pageFrames.indices))
        _arranged = _order
    }

    /// Moving everything on the pages takes time, so it is done once and not after each drag.
    private func arrange() {
        guard order != arranged else { return }
        let positions = Dictionary(uniqueKeysWithValues: arranged.enumerated().map { ($1, $0) })
        let moved = order.compactMap { positions[$0] }
        arranged = order
        onArrange(moved)
    }

    private func delete(_ page: Int) { withAnimation { order.removeAll { $0 == page } } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(order, id: \.self) { page in
                        let position = order.firstIndex(of: page) ?? 0
                        Button {
                            arrange()
                            onOpen(position)
                            dismiss()
                        } label: {
                            HStack(spacing: 20) {
                                PageThumbnail(thumbnails: thumbnails, page: page).frame(width: 110, height: 140)
                                Text("\(position + 1)페이지").foregroundStyle(.black)
                            }
                        }
                        .swipeActions(allowsFullSwipe: false) {
                            // A note keeps at least one page.
                            if order.count > 1 {
                                Button("삭제", systemImage: "trash") {
                                    if note.isEmpty(page: page) { delete(page) } else { deleting = page }
                                }
                                .tint(.red)
                            }
                        }
                    }
                    .onMove { order.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("누르면 그 페이지로 이동하고, 길게 눌러 끌면 순서가 바뀝니다. 왼쪽으로 밀면 지울 수 있습니다.")
                }
            }
            .navigationTitle("페이지 미리보기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("완료") { dismiss() } }
            .alert("이 페이지를 지울까요?", isPresented: .isPresent($deleting), presenting: deleting) { page in
                Button("지우기", role: .destructive) { delete(page) }
                Button("취소", role: .cancel) {}
            } message: { _ in
                Text("페이지에 있는 내용과 필기가 함께 지워지고, 되돌릴 수 없습니다.")
            }
            .onDisappear(perform: arrange)
            // The app may be closed from there.
            .onChange(of: scenePhase) { if scenePhase != .active { arrange() } }
        }
    }
}
