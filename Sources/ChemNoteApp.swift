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
    @State private var open: UUID?
    @State private var folder: UUID?
    @State private var deleting: Note?
    @State private var renaming: Note?
    @State private var deletingFolder: Folder?
    /// Also a new folder that has no name yet.
    @State private var namingFolder: Folder?
    @State private var newTitle = ""
    @State private var importing = false
    @State private var showingSettings = false
    @State private var query = ""
    /// The notes with the searched words on a page.
    @State private var matches: Set<UUID> = []
    @State private var isSearching = false
    @State private var unread = 0

    var body: some View {
        Group {
            // Not pushed, because swiping back would get in the way of drawing.
            if let note = store.notes.first(where: { $0.id == open }) {
                NavigationStack {
                    NoteEditor(note: store.binding(for: note), find: matches.contains(note.id) ? query : "")
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("노트 목록", systemImage: "chevron.left") { open = nil }
                            }
                        }
                }
                .id(note.id)
            } else {
                NavigationStack { libraryWithAlerts }
            }
        }
        .alert("파일 오류", isPresented: .isPresent($store.error), presenting: store.error) { _ in
            Button("확인") {}
        } message: { Text($0) }
    }

    private var cards: some View {
        let isFiltered = !query.searchKey.isEmpty
        let notes = isFiltered
            ? store.notes.filter { $0.title.searchKey.contains(query.searchKey) || matches.contains($0.id) }
            : store.notes(in: folder)
        let folders = folder == nil && !isFiltered ? store.folders : []
        return ScrollView {
            if isSearching { ProgressView("노트를 읽는 중").padding(.top, 24) }
            if unread > 0 { Text("노트 \(unread)개는 손글씨를 읽지 못했습니다.").foregroundStyle(.red).padding(.top, 24) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 24, alignment: .top)], spacing: 32) {
                ForEach(folders) { folderCard($0) }
                ForEach(notes) { noteCard($0) }
            }
            .padding(24)
        }
        .background(Color(.systemGroupedBackground))
        .overlay {
            if isFiltered {
                if notes.isEmpty, !isSearching { ContentUnavailableView.search(text: query) }
            } else if notes.isEmpty, folders.isEmpty {
                ContentUnavailableView("오른쪽 위에서 새 노트를 만드세요", systemImage: "pencil.and.scribble")
            }
        }
    }

    @ToolbarContentBuilder
    private var libraryBar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            if folder != nil {
                Button("모든 노트", systemImage: "chevron.left") { folder = nil }
            }
            Button("설정", systemImage: "gearshape") { showingSettings = true }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if folder == nil {
                Button("새 폴더", systemImage: "folder.badge.plus") { name(Folder(name: "")) }
            }
            Button("PDF 불러오기", systemImage: "doc.badge.plus") { importing = true }
            Menu("새 노트", systemImage: "square.and.pencil") {
                ForEach(Paper.allCases, id: \.self) { paper in
                    Button(paper.name) { open = store.add(paper, in: folder) }
                }
            }
        }
    }

    private var library: some View {
        cards
            .navigationTitle(store.folders.first { $0.id == folder }?.name ?? "노트")
            .toolbar { libraryBar }
            .searchable(text: $query, prompt: "제목, 텍스트, 손글씨 검색")
            .task(id: query) { await search() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
                switch result {
                case .success(let file):
                    if let id = store.importPDF(file, in: folder) { open = id }
                case .failure(let failure):
                    store.error = failure.localizedDescription
                }
            }
            .sheet(isPresented: $showingSettings) { SettingsView() }
    }

    /// Shows each note as soon as the words are found in it.
    private func search() async {
        matches = []
        unread = 0
        isSearching = !query.searchKey.isEmpty
        // Waits until the typing stops.
        guard isSearching, (try? await Task.sleep(for: .seconds(0.4))) != nil else { return }
        let words = query
        for note in store.notes {
            let result = await inBackground { try note.find(words) }
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let places): if !places.isEmpty { matches.insert(note.id) }
            case .failure: unread += 1
            }
        }
        isSearching = false
    }

    private var libraryWithAlerts: some View {
        library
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
            .alert("폴더 이름", isPresented: .isPresent($namingFolder), presenting: namingFolder) { folder in
                TextField("이름", text: $newTitle)
                Button("저장") {
                    let isBlank = newTitle.allSatisfy(\.isWhitespace)
                    store.save(Folder(id: folder.id, name: isBlank ? "새 폴더" : newTitle))
                }
                Button("취소", role: .cancel) {}
            }
            .alert("폴더를 삭제할까요?", isPresented: .isPresent($deletingFolder), presenting: deletingFolder) { folder in
                Button("삭제", role: .destructive) { store.delete(folder) }
                Button("취소", role: .cancel) {}
            } message: { _ in
                Text("안에 있는 노트는 삭제되지 않고 노트 목록으로 나옵니다.")
            }
    }

    private func noteCard(_ note: Note) -> some View {
        Button { open = note.id } label: {
            VStack(spacing: 6) {
                PageThumbnail(thumbnails: Thumbnails(note: note), page: 0).frame(height: 220)
                Text(note.title.isEmpty ? "제목 없음" : note.title).lineLimit(1)
                Text(note.created, format: .dateTime.year().month().day())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("note")
        .contextMenu {
            Button("이름 변경", systemImage: "pencil") {
                newTitle = note.title
                renaming = note
            }
            if !store.folders.isEmpty {
                Menu("폴더로 이동", systemImage: "folder") {
                    if folder != nil { Button("폴더 밖으로") { move(note, to: nil) } }
                    ForEach(store.folders.filter { $0.id != folder }) { target in
                        Button(target.name) { move(note, to: target.id) }
                    }
                }
            }
            Button("삭제", systemImage: "trash", role: .destructive) { deleting = note }
        }
    }

    private func folderCard(_ folder: Folder) -> some View {
        Button { self.folder = folder.id } label: {
            VStack(spacing: 6) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 110))
                    .foregroundStyle(.tint)
                    .frame(height: 220, alignment: .bottom)
                    .accessibilityHidden(true)
                Text(folder.name).lineLimit(1)
                Text("노트 \(store.notes(in: folder.id).count)개")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("folder")
        .contextMenu {
            Button("이름 변경", systemImage: "pencil") { name(folder) }
            Button("삭제", systemImage: "trash", role: .destructive) { deletingFolder = folder }
        }
    }

    private func name(_ folder: Folder) {
        newTitle = folder.name
        namingFolder = folder
    }

    private func move(_ note: Note, to folder: UUID?) {
        store.binding(for: note).wrappedValue.folder = folder
    }
}

extension Binding where Value == Bool {
    /// True while the optional holds a value; dismissing clears it.
    static func isPresent<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}
