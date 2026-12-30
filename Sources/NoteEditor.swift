import SwiftUI
import PencilKit

struct NoteEditor: View {
    @Binding var note: Note
    @AppStorage("provider") private var provider = Provider.claude
    @AppStorage("fingerDraws") private var fingerDraws = !UIPencilInteraction.prefersPencilOnlyDrawing
    @Environment(\.preferredPencilDoubleTapAction) private var doubleTapAction
    @State private var tools = ToolSettings.load()
    /// The tool to return to when the Pencil is double-tapped while erasing.
    @State private var toolBeforeEraser = ToolSettings.Kind.pen
    @State private var ref = CanvasRef()
    @State private var selecting = false
    @State private var selected: UUID?
    @State private var pickingFont: Formula?
    @State private var box: CGRect?
    @State private var busy = false
    @AppStorage("viaApp") private var viaApp = false
    @State private var handoff: Handoff?
    @State private var showingSettings = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            ToolBar(settings: $tools, ref: ref)
            NoteCanvas(
                drawing: $note.drawing, formulas: $note.formulas, selected: $selected,
                pageSize: note.size, pageCount: note.pageCount, paper: note.paper ?? .plain,
                pdf: note.pdfSize == nil ? nil : note.pdfURL,
                tools: tools, fingerDraws: fingerDraws, ref: ref, onAction: perform
            )
            .background(Color(.systemGray5))
            .overlay { if selecting { selectionLayer } }
            if note.formulas.contains(where: { $0.ink == nil }) { formulaList }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                TextField("제목", text: $note.title)
                    .multilineTextAlignment(.center)
                    .frame(width: 260)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if let formula = note.formulas.first(where: { $0.id == selected && $0.ink != nil }) {
                    styleMenu(for: formula)
                }
                if busy {
                    ProgressView().accessibilityLabel("변환 중")
                } else {
                    Button(selecting ? "취소" : "텍스트 변환") {
                        if !viaApp, APIKey.load(for: provider) == nil {
                            showingSettings = true
                        } else {
                            selecting.toggle()
                        }
                    }
                }
                if note.pdfSize == nil {
                    Menu("페이지", systemImage: "doc.badge.gearshape") {
                        if let count = note.pageCount {
                            Button("페이지 추가", systemImage: "plus") { note.pageCount = count + 1 }
                            Button("빈 마지막 페이지 삭제", systemImage: "minus") { note.pageCount = count - 1 }
                                .disabled(!note.canRemoveLastPage)
                        }
                        Picker("용지", selection: Binding(get: { note.paper ?? .plain }, set: { note.paper = $0 })) {
                            ForEach(Paper.allCases, id: \.self) { Text($0.name).tag($0) }
                        }
                    }
                }
                Menu("확대/축소", systemImage: "plus.magnifyingglass") {
                    Button("확대", systemImage: "plus.magnifyingglass") { zoom { $0.zoomScale * 1.5 } }
                    Button("축소", systemImage: "minus.magnifyingglass") { zoom { $0.zoomScale / 1.5 } }
                    Button("실제 크기 (100%)") { zoom { _ in 1 } }
                    Button("너비에 맞추기") { zoom { $0.minimumZoomScale } }
                }
            }
        }
        .sheet(isPresented: $showingSettings) { SettingsView() }
        .sheet(item: $handoff) { handoff in
            HandoffView(handoff: handoff) { note.formulas.append(Formula(text: $0, area: handoff.area)) }
        }
        .onChange(of: tools) { old, new in
            if new.kind == .eraser, old.kind != .eraser { toolBeforeEraser = old.kind }
            new.save()
        }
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

    private var selectionLayer: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.08)
            if let box {
                Rectangle()
                    .stroke(.blue, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .frame(width: box.width, height: box.height)
                    .offset(x: box.minX, y: box.minY)
            } else {
                Text("변환할 필기를 드래그해서 감싸세요")
                    .padding(10)
                    .background(.thinMaterial, in: Capsule())
                    .frame(maxWidth: .infinity)
                    .padding(.top, 16)
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 10)
                .onChanged { drag in
                    box = CGRect(
                        x: min(drag.startLocation.x, drag.location.x),
                        y: min(drag.startLocation.y, drag.location.y),
                        width: abs(drag.translation.width),
                        height: abs(drag.translation.height)
                    )
                }
                .onEnded { _ in
                    if let box { convert(box) }
                    box = nil
                    selecting = false
                }
        )
    }

    /// The conversions that are not on the page yet. The others have a menu there.
    private var formulaList: some View {
        List {
            ForEach(note.formulas.filter { $0.ink == nil }) { formula in
                HStack(spacing: 20) {
                    TextField("변환한 텍스트", text: binding(for: formula).text, axis: .vertical)
                        .font(.title3)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if formula.area != nil {
                        Button("텍스트로 교체") { updatePage { $0.placeText(formula.id) } }
                    }
                    Button("복사", systemImage: "doc.on.doc") { perform(.copy, on: formula) }
                    Button("삭제", systemImage: "trash", role: .destructive) { perform(.delete, on: formula) }
                }
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
            }
        }
        .listStyle(.plain)
        .frame(height: 180)
    }

    private func perform(_ action: TextAction, on formula: Formula) {
        switch action {
        case .restoreInk: updatePage { $0.restoreInk(formula.id) }
        case .pickFont: pickingFont = formula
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
        return Menu("글꼴과 크기", systemImage: "textformat") {
            Button("글꼴 선택") { pickingFont = formula }
            if formula.fontName != nil {
                Button("기본 글꼴로") { text.wrappedValue.fontName = nil }
            }
            Button("크게") { text.wrappedValue.scaleText(by: 1.1) }
            Button("작게") { text.wrappedValue.scaleText(by: 1 / 1.1) }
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

    private func zoom(_ scale: (PageCanvas) -> CGFloat) {
        guard let canvas = ref.view else { return }
        canvas.zoom(to: scale(canvas))
    }

    /// Applies a change that can move strokes, then shows the new drawing on the canvas.
    private func updatePage(_ change: (inout Note) -> Void) {
        var changed = note
        change(&changed)
        let inkMoved = changed.drawing != note.drawing
        note = changed
        guard inkMoved, let canvas = ref.view else { return }
        canvas.drawing = changed.drawing
        // Older undo steps refer to strokes that were just moved. Cleared on the next turn of
        // the run loop, because an undo group may still be open during this one.
        DispatchQueue.main.async { canvas.undoManager?.removeAllActions() }
    }

    private func convert(_ box: CGRect) {
        guard let canvas = ref.view else { return }
        let area = box.offsetBy(dx: canvas.contentOffset.x, dy: canvas.contentOffset.y)
            .applying(CGAffineTransform(scaleX: 1 / canvas.zoomScale, y: 1 / canvas.zoomScale))
        guard box.width >= 20, box.height >= 20,
              note.drawing.strokes.contains(where: { $0.renderBounds.intersects(area) }) else {
            error = "선택한 영역에 필기가 없습니다."
            return
        }
        let png = note.drawing.png(of: area)
        if viaApp {
            handoff = Handoff(png: png, area: area)
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                let found = try await recognizeText(png: png, using: provider)
                if found.isEmpty {
                    self.error = "글자를 찾지 못했습니다. 더 넓게 감싸거나 또렷하게 써 보세요."
                } else {
                    note.formulas.append(Formula(text: found.joined(separator: "\n"), area: area))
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
