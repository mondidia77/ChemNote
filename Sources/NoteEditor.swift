import SwiftUI
import PencilKit

struct NoteEditor: View {
    @Binding var note: Note
    @AppStorage("provider") private var provider = Provider.claude
    @State private var ref = CanvasRef()
    @State private var selecting = false
    @State private var selected: UUID?
    @State private var pickingFont: Formula?
    @State private var box: CGRect?
    @State private var busy = false
    @State private var editingKey = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            NoteCanvas(drawing: $note.drawing, formulas: $note.formulas, selected: $selected, ref: ref)
                .overlay { if selecting { selectionLayer } }
            if !note.formulas.isEmpty { formulaList }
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
                    Button(selecting ? "취소" : "화학식 변환") {
                        if APIKey.load(for: provider) == nil {
                            editingKey = true
                        } else {
                            selecting.toggle()
                        }
                    }
                }
                Button("API 키", systemImage: "key") { editingKey = true }
            }
        }
        .sheet(isPresented: $editingKey) { KeySheet() }
        .sheet(item: $pickingFont) { formula in
            FontPicker { binding(for: formula).wrappedValue.fontName = $0 }
        }
        .alert("변환하지 못했습니다", isPresented: .isPresent($error), presenting: error) { _ in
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
                Text("변환할 화학식을 드래그해서 감싸세요")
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

    private var formulaList: some View {
        List {
            ForEach(note.formulas) { formula in
                HStack(spacing: 20) {
                    TextField("화학식", text: binding(for: formula).text, axis: .vertical)
                        .font(.title3)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if formula.area != nil {
                        let id = formula.id
                        if formula.ink == nil {
                            Button("텍스트로 교체") { updatePage { $0.placeText(id) } }
                        } else {
                            Button("필기로 되돌리기") { updatePage { $0.restoreInk(id) } }
                            styleMenu(for: formula)
                        }
                    }
                    Button("복사", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = formula.text
                    }
                    Button("삭제", systemImage: "trash", role: .destructive) {
                        let id = formula.id
                        updatePage {
                            // Deleting replaced text brings the handwriting back instead of losing it.
                            $0.restoreInk(id)
                            $0.formulas.removeAll { $0.id == id }
                        }
                    }
                }
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
            }
        }
        .listStyle(.plain)
        .frame(height: 180)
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
        guard area.width >= 20, area.height >= 20,
              note.drawing.strokes.contains(where: { $0.renderBounds.intersects(area) }) else {
            error = "선택한 영역에 필기가 없습니다."
            return
        }
        let png = note.drawing.png(of: area)
        busy = true
        Task {
            defer { busy = false }
            do {
                let found = try await recognizeFormulas(png: png, using: provider)
                if found.isEmpty {
                    self.error = "화학식을 찾지 못했습니다. 더 넓게 감싸거나 또렷하게 써 보세요."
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

struct KeySheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("provider") private var provider = Provider.claude
    @State private var choice = Provider.claude
    @State private var key = ""
    @State private var error: String?

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasKey: Bool { APIKey.load(for: choice) != nil }

    var body: some View {
        NavigationStack {
            Form {
                Picker("서비스", selection: $choice) {
                    ForEach(Provider.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                Section {
                    SecureField(hasKey ? "저장된 키 사용 중 (바꾸려면 새 키 입력)" : choice.keyHint, text: $key)
                } footer: {
                    Text("키는 이 iPad의 키체인에만 저장됩니다. \(choice.notice)")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("인식 서비스와 API 키")
            .onAppear { choice = provider }
            // A key typed for one service must not be saved for another.
            .onChange(of: choice) { key = "" }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        do {
                            if !trimmedKey.isEmpty { try APIKey.save(trimmedKey, for: choice) }
                            provider = choice
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                    .disabled(trimmedKey.isEmpty && !hasKey)
                }
            }
        }
    }
}
