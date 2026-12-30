import SwiftUI

@main
struct ChemNoteApp: App {
    var body: some Scene {
        WindowGroup {
            NoteList()
                .preferredColorScheme(.light)
        }
    }
}

struct NoteList: View {
    @State private var store = NoteStore()
    @State private var selection: UUID?
    @State private var deleting: Note?
    @State private var renaming: Note?
    @State private var newTitle = ""
    @State private var importing = false
    @State private var showingSettings = false

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(store.notes) { note in
                    Text(note.title.isEmpty ? "제목 없음" : note.title)
                        .tag(note.id)
                        .swipeActions {
                            Button("삭제") { deleting = note }
                                .tint(.red)
                            Button("이름 변경") { rename(note) }
                        }
                        .contextMenu {
                            Button("이름 변경", systemImage: "pencil") { rename(note) }
                            Button("삭제", systemImage: "trash", role: .destructive) { deleting = note }
                        }
                }
            }
            .navigationTitle("노트")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("설정", systemImage: "gearshape") { showingSettings = true }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("PDF 불러오기", systemImage: "doc.badge.plus") { importing = true }
                    Menu("새 노트", systemImage: "square.and.pencil") {
                        ForEach(Paper.allCases, id: \.self) { paper in
                            Button(paper.name) { selection = store.add(paper) }
                        }
                    }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
                switch result {
                case .success(let file):
                    if let id = store.importPDF(file) { selection = id }
                case .failure(let failure):
                    store.error = failure.localizedDescription
                }
            }
            .sheet(isPresented: $showingSettings) { SettingsView() }
        } detail: {
            if let note = store.notes.first(where: { $0.id == selection }) {
                NoteEditor(note: store.binding(for: note))
                    .id(note.id)
            } else {
                ContentUnavailableView("노트를 선택하거나 새로 만드세요", systemImage: "pencil.and.scribble")
            }
        }
        .alert("노트를 삭제할까요?", isPresented: .isPresent($deleting), presenting: deleting) { note in
            Button("삭제", role: .destructive) { store.delete(note) }
            Button("취소", role: .cancel) {}
        } message: { _ in
            Text("삭제한 노트는 되돌릴 수 없습니다.")
        }
        .alert("이름 변경", isPresented: .isPresent($renaming), presenting: renaming) { note in
            TextField("이름", text: $newTitle)
            Button("저장") { store.binding(for: note).wrappedValue.title = newTitle }
            Button("취소", role: .cancel) {}
        }
        .alert("파일 오류", isPresented: .isPresent($store.error), presenting: store.error) { _ in
            Button("확인") {}
        } message: { Text($0) }
    }

    private func rename(_ note: Note) {
        newTitle = note.title
        renaming = note
    }
}

extension Binding where Value == Bool {
    /// True while the optional holds a value; dismissing clears it.
    static func isPresent<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}
