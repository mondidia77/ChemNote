import SwiftUI
import PencilKit
import PhotosUI

struct NoteEditor: View {
    @Binding var note: Note
    @AppStorage("provider") private var provider = Provider.claude
    @AppStorage("fingerDraws") private var fingerDraws = !UIPencilInteraction.prefersPencilOnlyDrawing
    @AppStorage("flipsPages") private var flipsPages = false
    @Environment(\.preferredPencilDoubleTapAction) private var doubleTapAction
    @State private var tools: ToolSettings
    /// The tool to return to when the Pencil is double-tapped while erasing.
    @State private var toolBeforeEraser = ToolSettings.Kind.pen
    @State private var ref: CanvasRef
    @State private var selected: UUID?
    @State private var pickingFont: Formula?
    @State private var busy = false
    @AppStorage("viaApp") private var viaApp = false
    @State private var handoff: Handoff?
    /// A structure from another app, shown once the sheet it came from is gone.
    @State private var handedBack: (handoff: Handoff, smiles: String)?
    @State private var draft: StructureDraft?
    @State private var graphDraft: GraphDraft?
    /// Waits until the keyboard is gone, which hides half of the page.
    @State private var placeGraph: (() -> Void)?
    @State private var pickingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var showingSettings = false
    @State private var showingPages = false
    @State private var showingPaper = false
    /// The page whose paper is chosen.
    @State private var paperPage = 0
    @State private var error: String?
    @State private var finding: Bool
    @State private var words: String
    @State private var found: [CGRect] = []
    @State private var currentFound = 0
    @State private var isReadingPDF = false
    /// The page shown by the reader, counted from 0, and the number of pages.
    @State private var page: (index: Int, count: Int)?
    /// The page shown by the canvas.
    @State private var canvasPage = 0
    @State private var outlineEntries: [OutlineEntry] = []
    @State private var showingOutline = false
    /// Of the conversions below the page.
    @State private var resultsHeight: CGFloat = 0
    /// Where the pages are on the screen.
    @State private var pagesArea = CGRect.zero

    /// Opens with these words marked on the page, unless they are empty. A `ref` that was used before brings back its place.
    init(note: Binding<Note>, find words: String = "", ref: CanvasRef = CanvasRef()) {
        _note = note
        _ref = State(initialValue: ref)
        _words = State(initialValue: words)
        _finding = State(initialValue: !words.isEmpty)
        // A PDF opens for reading, other notes for writing.
        var tools = ToolSettings.load()
        if note.wrappedValue.pdfSize != nil {
            tools.kind = .read
        } else if [.read, .select].contains(tools.kind) {
            tools.pen = tools.pen
        }
        if let kind = ref.kind { tools.kind = kind }
        tools.onDark = note.wrappedValue.isDark(page: 0)
        _tools = State(initialValue: tools)
    }

    private var isReading: Bool { tools.kind == .read }

    /// The canvas stays below the reader, so that it keeps its undo steps.
    private var pages: some View {
        ZStack(alignment: .bottom) {
            canvas
                .opacity(isReading ? 0 : 1)
                .allowsHitTesting(!isReading)
            if isReading {
                PDFReader(
                    note: note, marks: found, currentMark: currentFound, ref: ref, flips: flipsPages,
                    onAddPage: addOuterPage, onPage: { page = ($0, $1) }, onTape: toggle,
                    onFolded: { ref.canvas?.fold($0) },
                    onPencil: { tools.pen = tools.pen })
                .id(flipsPages)
            }
            if let page = shownPage {
                Button("\(page.index + 1) / \(page.count)") { showingPages = true }
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(16)
                    .accessibilityHint("페이지 미리보기를 엽니다")
                    // In the corner it is less in the way of writing.
                    .frame(maxWidth: .infinity, alignment: isReading ? .center : .trailing)
            }
        }
        .sheet(isPresented: $showingOutline) { outlineList }
        .task {
            guard note.pdfSize != nil else { return }
            let file = note.pdfURL
            outlineEntries = await Task.detached { outline(of: file) }.value
        }
    }

    /// What the page number shows. A canvas that scrolls has none.
    private var shownPage: (index: Int, count: Int)? {
        if isReading { return page }
        return flipsPages ? (index: canvasPage, count: note.pageFrames.count) : nil
    }

    private var currentPage: Int { isReading ? page?.index ?? 0 : canvasPage }

    private var paperTitle: String { note.pdfSize == nil ? "용지와 배경색" : "이 페이지의 용지와 배경색" }

    private var canvas: some View {
        NoteCanvas(
            drawing: $note.drawing, formulas: $note.formulas, tapes: $note.tapes, cards: $note.cards, selected: $selected,
            pageSize: note.size, pageCount: note.pageCount, paper: note.paper ?? .plain, paperColor: note.paperColor ?? Paper.white, pageStyles: note.pageStyles, darkAreas: note.darkAreas,
            pdf: note.pdfSize == nil ? nil : note.pdfURL, pdfOrder: note.pdfOrder,
            frames: note.pageFrames, flips: flipsPages, onPage: { canvasPage = $0 }, onAddPage: addOuterPage,
            marks: found, currentMark: currentFound, isReadingPDF: $isReadingPDF, onFailure: { error = $0 },
            tools: tools, fingerDraws: fingerDraws, ref: ref, onAction: perform, onConvert: { convert($0, to: $1) },
            onDraw: { draft = StructureDraft(point: $0, structure: Chemistry.read($1) ?? .empty) }, capture: note.capture,
            onPickCard: { tools.kind = .lasso },
            onEditGraph: { card in
                if let graph = card.graph { graphDraft = GraphDraft(id: card.id, graph: graph, isPlaced: true) }
            }
        )
        .background(Color(.systemGray5))
    }

    var body: some View {
        VStack(spacing: 0) {
            ToolBar(settings: $tools, ref: ref, isPDF: note.pdfSize != nil, area: pagesArea, tapes: $note.tapes) {
                Button { showingPages = true } label: { barLabel("페이지 목차", "sidebar.left") }
                Button { finding = true } label: { barLabel("찾기", "magnifyingglass") }
            } trailing: {
                noteButtons
            }
            // Its options lie over the pages.
            .zIndex(1)
            if finding {
                FindBar(note: note, words: $words, found: $found, current: $currentFound, onShow: show) {
                    finding = false
                    found = []
                }
            }
            pages.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { pagesArea = $0 }
            if note.formulas.contains(where: { $0.ink == nil }) { formulaList }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showingSettings) { SettingsView() }
        .sheet(isPresented: $showingPages) {
            PagesView(note: note, onArrange: { order in updatePage { $0.arrangePages(order) } }, onOpen: showPage)
        }
        .sheet(isPresented: $showingPaper) {
            let style = note.style(of: paperPage)
            PaperPicker(title: paperTitle, paper: style.paper, color: style.color) { new in
                updatePage { $0.setPaper(style.paper, color: new, page: paperPage) }
            } onPick: { new in
                updatePage { $0.setPaper(new, color: style.color, page: paperPage) }
                showingPaper = false
            }
        }
        .sheet(item: $handoff, onDismiss: {
            guard let (handoff, answer) = handedBack else { return }
            handedBack = nil
            let reading = try? JSONDecoder().decode(StructureReading.self, from: Data(answer.utf8))
            // Some answer with SMILES anyway.
            let structure = reading.map { Chemistry.read($0) } ?? Chemistry.read(answer)
            check(structure, uncertain: reading?.uncertain ?? [], png: handoff.handwriting, area: handoff.area)
        }) { handoff in
            HandoffView(handoff: handoff) {
                if handoff.isStructure { return handedBack = (handoff, $0) }
                note.formulas.append(Formula(text: $0, area: handoff.area, strokes: handoff.strokes))
            }
        }
        .fullScreenCover(item: $draft) { draft in
            StructureView(draft: draft) { finish(draft, with: $0) }
        }
        .sheet(item: $graphDraft) {
            placeGraph?()
            placeGraph = nil
        } content: { draft in
            GraphView(draft: draft) { graph in placeGraph = { place(graph, from: draft) } }
        }
        .photosPicker(isPresented: $pickingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, new in
            guard let new else { return }
            photo = nil
            Task { await place(new) }
        }
        .onChange(of: tools) { old, new in
            ref.kind = new.kind
            if new.kind == .read { selected = nil }
            if new.kind == .eraser, old.kind != .eraser { toolBeforeEraser = old.kind }
            new.save()
        }
        .onChange(of: note.isDark(page: canvasPage)) { tools.onDark = note.isDark(page: canvasPage) }
        .onPencilDoubleTap { _ in
            guard doubleTapAction != .ignore else { return }
            tools.kind = tools.kind == .eraser ? toolBeforeEraser : .eraser
        }
        .onAppear {
            if note.pdfSize != nil, PDFPages(url: note.pdfURL) == nil {
                error = "이 노트의 PDF 파일을 열 수 없습니다. 필기는 그대로 있습니다."
            }
        }
        .sheet(item: $pickingFont) { formula in
            FontPicker { binding(for: formula).wrappedValue.fontName = $0 }
        }
        .alert("완료하지 못했습니다", isPresented: .isPresent($error), presenting: error) { _ in
            Button("확인") {}
        } message: { Text($0) }
    }

    /// The right end of the tool bar.
    @ViewBuilder private var noteButtons: some View {
        if let formula = note.formulas.first(where: { $0.id == selected && $0.ink != nil }) {
            styleMenu(for: formula)
        }
        if busy || isReadingPDF {
            ProgressView().tint(.white).frame(width: 44).accessibilityLabel(busy ? "변환 중" : "PDF 글자 읽는 중")
        }
        Button { pickingPhoto = true } label: { barLabel("사진 넣기", "photo") }
        Button { graphDraft = GraphDraft() } label: { barLabel("그래프 그리기", "chart.xyaxis.line") }
        if let addOuterPage {
            Menu {
                Button("이 페이지 뒤에 빈 페이지 추가", systemImage: "plus.rectangle.on.rectangle") {
                    addPage(at: currentPage + 1)
                }
                Button("맨 끝에 빈 페이지 추가", systemImage: "plus") { addOuterPage(false) }
                Button("빈 마지막 페이지 삭제", systemImage: "minus") { updatePage { $0.removeLastPage() } }
                    .disabled(!note.canRemoveLastPage)
            } label: {
                barLabel("페이지 추가", "doc.badge.plus")
            }
        }
        ShareLink(item: NotePDF(note: note), preview: SharePreview(note.title)) {
            barLabel("PDF로 내보내기", "square.and.arrow.up")
        }
        Menu {
            if !outlineEntries.isEmpty {
                Button("목차", systemImage: "list.bullet.indent") { showingOutline = true }
            }
            if note.canAddPages {
                Picker("넘기는 방식", selection: $flipsPages) {
                    Label("위아래로 스크롤", systemImage: "arrow.up.and.down").tag(false)
                    Label("좌우로 넘기기", systemImage: "arrow.left.and.right").tag(true)
                }
            }
            Button(paperTitle, systemImage: "doc.text.image") {
                paperPage = currentPage
                showingPaper = true
            }
            // The pages of the file stay as they are.
            .disabled(note.pdfSize != nil && !note.isAdded(page: currentPage))
            Section("확대/축소") {
                Button("확대", systemImage: "plus.magnifyingglass") { zoom { $0.zoomScale * 1.5 } }
                Button("축소", systemImage: "minus.magnifyingglass") { zoom { $0.zoomScale / 1.5 } }
                Button("실제 크기 (100%)") { zoom { _ in 1 } }
                Button("너비에 맞추기") { zoom { $0.minimumZoomScale } }
            }
        } label: {
            barLabel("더 보기", "ellipsis.circle")
        }
    }

    private func barLabel(_ name: String, _ icon: String) -> some View {
        Label(name, systemImage: icon).labelStyle(.iconOnly)
    }

    private var outlineList: some View {
        NavigationStack {
            // Some pages of the file may be deleted.
            List(outlineEntries.filter { note.pdfOrder?.contains($0.page) ?? true }) { entry in
                Button(entry.title) {
                    // The pages may be in another order than in the file.
                    showPage(note.pdfOrder?.firstIndex(of: entry.page) ?? entry.page)
                    showingOutline = false
                }
                .foregroundStyle(.primary)
                .padding(.leading, CGFloat(entry.level) * 20)
            }
            .navigationTitle("목차")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("완료") { showingOutline = false } }
        }
    }

    private func toggle(_ tape: Tape) {
        guard let index = note.tapes?.firstIndex(where: { $0.id == tape.id }) else { return }
        note.tapes?[index].isHiding.toggle()
    }

    /// The conversions that are not on the page yet. The others have a menu there.
    private var formulaList: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(note.formulas.filter { $0.ink == nil }) { formula in
                    HStack(spacing: 20) {
                        VStack(alignment: .leading, spacing: 4) {
                            TextField("변환한 텍스트", text: binding(for: formula).text, axis: .vertical)
                                .font(.title3)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                            if formula.isSentence != true {
                                ForEach(formulaWarnings(formula.text), id: \.self) { warning in
                                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                                        .labelStyle(.titleAndIcon)
                                        .font(.footnote)
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                        if formula.area != nil {
                            Button("텍스트로 교체") { updatePage { $0.placeText(formula.id) } }
                        }
                        Button("복사", systemImage: "doc.on.doc") { perform(.copy, on: formula) }
                        Button("삭제", systemImage: "trash", role: .destructive) { perform(.delete, on: formula) }
                    }
                    .buttonStyle(.borderless)
                    .labelStyle(.iconOnly)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    Divider()
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resultsHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        // As high as the results, until they would take too much of the page.
        .frame(height: min(resultsHeight, 180))
        .background(Color(.systemBackground))
    }

    private func perform(_ action: TextAction, on formula: Formula) {
        switch action {
        case .restoreInk: updatePage { $0.restoreInk(formula.id) }
        case .pickFont: pickingFont = formula
        case .editStructure:
            guard let structure = formula.structure else { return }
            draft = StructureDraft(id: formula.id, structure: structure)
        case .copy: UIPasteboard.general.string = formula.text
        case .delete:
            updatePage {
                // Deleting replaced text brings the handwriting back instead of losing it.
                $0.restoreInk(formula.id)
                $0.formulas.removeAll { $0.id == formula.id }
            }
        }
    }

    private func styleMenu(for formula: Formula) -> some View {
        let text = binding(for: formula)
        return Menu {
            if formula.structure == nil {
                Button("글꼴 선택") { pickingFont = formula }
            }
            if formula.fontName != nil {
                Button("기본 글꼴로") { text.wrappedValue.fontName = nil }
            }
            Button("크게") { text.wrappedValue.scaleText(by: 1.1) }
            Button("작게") { text.wrappedValue.scaleText(by: 1 / 1.1) }
        } label: {
            barLabel("글꼴과 크기", "textformat")
        }
    }

    /// Looks the formula up by id. `ForEach($note.formulas)` binds by index, which can crash after a deletion.
    private func binding(for formula: Formula) -> Binding<Formula> {
        Binding(
            get: { note.formulas.first { $0.id == formula.id } ?? formula },
            set: { new in
                guard let index = note.formulas.firstIndex(where: { $0.id == new.id }) else { return }
                note.formulas[index] = new
            }
        )
    }

    /// Changes what the canvas shows, and the reader with it.
    private func move(_ change: (PageCanvas) -> Void) {
        guard let canvas = ref.view else { return }
        ref.reader?.moveCanvas()
        change(canvas)
        ref.reader?.followCanvas()
    }

    private func showPage(_ index: Int) {
        let frames = note.pageFrames
        guard frames.indices.contains(index) else { return }
        move { canvas in
            canvas.setPages(frames, flips: flipsPages)
            canvas.show(page: index)
        }
    }

    /// Shows the new page once the canvas and the reader have it.
    private func addPage(at position: Int) {
        ref.view?.wantedPage = position
        ref.reader?.wantedPage = position
        updatePage { $0.insertPage(at: position) }
    }

    /// Adds a page before the first (true) or after the last one. Nil when the note cannot have more pages.
    private var addOuterPage: ((Bool) -> Void)? {
        guard note.canAddPages else { return nil }
        return { addPage(at: $0 ? 0 : note.pageFrames.count) }
    }

    private func show(_ place: CGRect) {
        move { $0.reveal(place, animated: !isReading) }
    }

    private func zoom(_ scale: (PageCanvas) -> CGFloat) {
        move { $0.zoom(to: scale($0)) }
    }

    /// Applies a change that can move strokes, then shows the new drawing on the canvas.
    private func updatePage(_ change: (inout Note) -> Void) {
        var changed = note
        change(&changed)
        let hasMoved = changed.drawing != note.drawing || changed.cards != note.cards
        note = changed
        guard hasMoved, let canvas = ref.view else { return }
        canvas.drawing = changed.drawing
        // Older undo steps refer to strokes that were just moved. Cleared on the next turn of
        // the run loop, because an undo group may still be open during this one.
        DispatchQueue.main.async { canvas.undoManager?.removeAllActions() }
    }

    private func convert(_ ink: PKDrawing, to kind: Conversion) {
        guard !busy else { return }
        guard kind != .graph else { return readGraph(ink) }
        guard kind != .sentence else { return convertOnDevice(ink) }
        guard viaApp || APIKey.load(for: provider) != nil else {
            showingSettings = true
            return
        }
        // Some white around the writing makes it easier to read.
        let png = ink.png(of: ink.bounds.insetBy(dx: -20, dy: -20))
        if viaApp {
            var new = Handoff(png: png, area: ink.bounds, isStructure: kind == .structure)
            new.strokes = ink.strokes.map(\.path.creationDate)
            handoff = new
            return
        }
        guard kind == .formula else {
            busy = true
            Task {
                defer { busy = false }
                do {
                    let reading = try await recognizeStructure(png: png, using: provider)
                    let structure = Chemistry.read(reading)
                    // Impossible bonds are more often misread than drawn, so the AI looks once more.
                    if let problems = structure?.warnings, !problems.isEmpty,
                       let again = try? await recognizeStructure(png: png, using: provider, problems: problems),
                       let second = Chemistry.read(again), second.warnings.count < problems.count {
                        return check(second, uncertain: again.uncertain, png: png, area: ink.bounds)
                    }
                    check(structure, uncertain: reading.uncertain, png: png, area: ink.bounds)
                } catch {
                    self.error = error.localizedDescription
                }
            }
            return
        }
        convert(ink) { [provider] in try await recognizeText(png: png, using: provider) }
    }

    /// Opens what was read for the user to compare. The handwriting stays as it is.
    private func check(_ structure: Structure?, uncertain: [String], png: Data, area: CGRect) {
        guard let structure else {
            error = (["구조식을 읽지 못했습니다. 필기는 그대로 있습니다."] + uncertain).joined(separator: "\n")
            return
        }
        draft = StructureDraft(handwriting: png, area: area, structure: structure, uncertain: uncertain)
    }

    private func finish(_ draft: StructureDraft, with structure: Structure) {
        if let point = draft.point {
            // Looks the same size at every zoom.
            let fontSize = min(max(18 / (ref.view?.zoomScale ?? 1), 12), 36)
            let size = structure.size(fontSize: fontSize)
            var formula = Formula(text: structure.smiles, ink: PKDrawing(), origin: CGPoint(
                x: max(min(point.x - size.width / 2, note.size.width - size.width), 0),
                y: max(min(point.y - size.height / 2, note.size.height - size.height), 0)), fontSize: fontSize)
            formula.structure = structure
            note.formulas.append(formula)
            selected = formula.id
            return
        }
        guard let area = draft.area else {
            // Already on the page, where it keeps its corner and the size of its letters.
            guard let index = note.formulas.firstIndex(where: { $0.id == draft.id }) else { return }
            note.formulas[index].text = structure.smiles
            note.formulas[index].structure = structure
            return
        }
        // As wide as the handwriting.
        let fontSize = min(max(area.width / structure.size(fontSize: 1).width, 12), 36)
        let size = structure.size(fontSize: fontSize)
        let corner = CGPoint(
            x: max(min(area.minX, note.size.width - size.width), 0), y: max(min(area.maxY + 20, note.size.height - size.height), 0))
        var formula = Formula(text: structure.smiles, ink: PKDrawing(), origin: corner, fontSize: fontSize)
        formula.structure = structure
        note.formulas.append(formula)
    }

    /// Where something of this shape fits on the visible page, at most as wide as a part of what is shown.
    private func place(for size: CGSize, part: CGFloat) -> CGRect {
        // The reader may show another place than the canvas below it.
        ref.reader?.moveCanvas()
        let whole = CGRect(origin: .zero, size: note.size)
        guard let canvas = ref.view else { return whole }
        let pages = note.pageFrames
        let page = pages.indices.contains(canvas.visiblePage) ? pages[canvas.visiblePage] : whole
        let seen = canvas.visibleArea.intersection(page)
        let area = seen.isEmpty ? page : seen
        let scale = min(area.width * part / size.width, area.height * 0.8 / size.height)
        let (wide, high) = (size.width * scale, size.height * scale)
        return CGRect(x: area.midX - wide / 2, y: area.midY - high / 2, width: wide, height: high)
    }

    private func place(_ item: PhotosPickerItem) async {
        busy = true
        defer { busy = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw AppError(errorDescription: "사진을 불러오지 못했습니다.")
            }
            let saved = try Card.savePhoto(data)
            ref.canvas?.insert(Card(frame: place(for: saved.size, part: 0.5), photo: saved.id))
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func place(_ graph: Graph, from draft: GraphDraft) {
        if draft.isPlaced {
            guard var card = note.cards?.first(where: { $0.id == draft.id }) else { return }
            card.graph = graph
            ref.canvas?.replace(card)
            return
        }
        var frame = place(for: CGSize(width: 1, height: 1), part: 0.4)
        if let area = draft.area {
            // Below the handwriting it was read from.
            frame.origin = CGPoint(
                x: max(min(area.minX, note.size.width - frame.width), 0), y: max(min(area.maxY + 20, note.size.height - frame.height), 0))
        }
        ref.canvas?.insert(Card(frame: frame, graph: graph))
    }

    /// The AI reads formulas better, but the iPad can do it too. Both are corrected by the user before the graph is placed.
    private func readGraph(_ ink: PKDrawing) {
        let png = ink.png(of: ink.bounds.insetBy(dx: -20, dy: -20))
        let usesAI = !viaApp && APIKey.load(for: provider) != nil
        busy = true
        Task {
            defer { busy = false }
            var lines = usesAI ? try? await recognizeFunctions(png: png, using: provider) : nil
            if lines == nil { lines = try? await Task.detached { try readSentences(in: ink) }.value }
            graphDraft = GraphDraft(
                graph: Graph(formulas: (lines ?? []).joined(separator: "\n")), handwriting: png, area: ink.bounds)
        }
    }

    private func convertOnDevice(_ ink: PKDrawing) {
        convert(ink, isSentence: true) { try await Task.detached { try readSentences(in: ink) }.value }
    }

    private func convert(_ ink: PKDrawing, isSentence: Bool? = nil, reading: @escaping () async throws -> [String]) {
        let area = ink.bounds
        let strokes = ink.strokes.map(\.path.creationDate)
        busy = true
        Task {
            defer { busy = false }
            do {
                let found = try await reading()
                if found.isEmpty {
                    self.error = "글자를 찾지 못했습니다. 또렷하게 써 보세요."
                } else {
                    var formula = Formula(text: found.joined(separator: "\n"), area: area, strokes: strokes)
                    formula.isSentence = isSentence
                    note.formulas.append(formula)
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The system's font list. Returns the PostScript name of the picked font.
struct FontPicker: UIViewControllerRepresentable {
    let onPick: (String?) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIFontPickerViewController {
        let configuration = UIFontPickerViewController.Configuration()
        configuration.includeFaces = true
        let controller = UIFontPickerViewController(configuration: configuration)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIFontPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: NSObject, UIFontPickerViewControllerDelegate {
        let parent: FontPicker

        init(parent: FontPicker) {
            self.parent = parent
        }

        func fontPickerViewControllerDidPickFont(_ controller: UIFontPickerViewController) {
            parent.onPick(controller.selectedFontDescriptor?.postscriptName)
            parent.dismiss()
        }

        func fontPickerViewControllerDidCancel(_ controller: UIFontPickerViewController) {
            parent.dismiss()
        }
    }
}
