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

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(store.notes) { note in
                    Text(note.title.isEmpty ? "제목 없음" : note.title)
                        .tag(note.id)
                        .swipeActions {
                            Button("삭제") { deleting = note }
                                .tint(.red)
                        }
                }
            }
            .navigationTitle("노트")
            .toolbar {
                Button("새 노트", systemImage: "square.and.pencil") {
                    selection = store.add()
                }
            }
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
        .alert("파일 오류", isPresented: .isPresent($store.error), presenting: store.error) { _ in
            Button("확인") {}
        } message: { Text($0) }
    }
}

extension Binding where Value == Bool {
    /// True while the optional holds a value; dismissing clears it.
    static func isPresent<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}
