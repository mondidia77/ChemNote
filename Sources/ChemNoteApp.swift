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
    /// The ids of the notes with a tab, separated by commas.
    @AppStorage("tabs") private var tabIDs = ""
    /// The note of the chosen tab, or nil for the list.
    @State private var open: UUID?
    /// The note beside the open one.
    @State private var side: UUID?
    /// What each tab shows, until the app is closed.
    @State private var refs: [UUID: CanvasRef] = [:]
    /// Whether the open note was chosen among search results.
    @State private var opensFound = false
    @State private var folder: UUID?
    @State private var deleting: Note?
    @State private var renaming: Note?
    @State private var deletingFolder: Folder?
    /// Also a new folder that has no name yet.
    @State private var namingFolder: Folder?
    @State private var newTitle = ""
    @State private var importing = false
    @State private var showingSettings = false
    @State private var choosingPaper = false
    /// Of the next new note.
    @AppStorage("paperColor") private var paperColor = Paper.white
    @State private var query = ""
    /// The notes with the searched words on a page.
    @State private var matches: Set<UUID> = []
    @State private var isSearching = false
    @State private var unread = 0

    var body: some View {
        VStack(spacing: 0) {
            TabStrip(
                tabs: tabs, others: store.notes.filter { note in !tabs.contains { $0.id == note.id } }, open: open, side: side,
                onHome: { show(nil) }, onOpen: { show($0) }, onClose: close, onRename: rename, onSide: showBeside)
            // Not pushed, because swiping back would get in the way of drawing.
            if let note = store.notes.first(where: { $0.id == open }) {
                editors(note, beside: store.notes.first { $0.id == side })
            } else {
                libraryWithAlerts
            }
        }
        .background {
            // One sky behind the clock, the tabs and what is below them.
            GeometryReader { area in
                NightSky()
                    .frame(height: area.safeAreaInsets.top + TabStrip.height + (open == nil ? Self.headerHeight + Self.corner : toolBarHeight))
                    .offset(y: -area.safeAreaInsets.top)
            }
        }
        .background(LightStatusBar())
        .environment(store)
        .alert("이름 변경", isPresented: .isPresent($renaming), presenting: renaming) { note in
            TextField("이름", text: $newTitle)
            Button("저장") { store.binding(for: note).wrappedValue.title = newTitle }
            Button("취소", role: .cancel) {}
        }
        .alert("파일 오류", isPresented: .isPresent($store.error), presenting: store.error) { _ in
            Button("확인") {}
        } message: { Text($0) }
    }

    /// Beside each other, or below each other on an upright iPad.
    private func editors(_ note: Note, beside other: Note?) -> some View {
        GeometryReader { area in
            // The keyboard must not turn them.
            let isWide = area.size.width > area.size.height + area.safeAreaInsets.bottom
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                NoteEditor(note: store.binding(for: note), find: opensFound ? query : "", ref: refs[note.id] ?? CanvasRef())
                    .id(note.id)
                if let other {
                    Color.night.frame(width: isWide ? 4 : nil, height: isWide ? nil : 4)
                    NoteEditor(note: store.binding(for: other), ref: refs[other.id] ?? CanvasRef())
                        .background(alignment: .top) { NightSky().frame(height: toolBarHeight) }
                        .id(other.id)
                }
            }
        }
    }

    /// Without the notes that were deleted.
    private var tabs: [Note] {
        tabIDs.split(separator: ",").compactMap { id in store.notes.first { $0.id.uuidString == id } }
    }

    private func setTabs(_ notes: [UUID]) { tabIDs = notes.map(\.uuidString).joined(separator: ",") }

    /// Shows a note in its tab, which is added when it has none, or the list.
    private func show(_ note: UUID?, found: Bool = false) {
        guard note != open else { return }
        rememberPlaces()
        if let note { addTab(note) }
        // The one beside it changes its place with the open one.
        if note == nil { side = nil } else if note == side { side = open }
        opensFound = found
        open = note
    }

    /// Shows a second note, or with nil only the open one again.
    private func showBeside(_ note: UUID?) {
        rememberPlaces()
        if let note { addTab(note) }
        side = note
    }

    private func rememberPlaces() {
        for note in [open, side] { if let note { refs[note]?.rememberPlace() } }
    }

    private func addTab(_ note: UUID) {
        let ids = tabs.map(\.id)
        if !ids.contains(note) { setTabs(ids + [note]) }
        if refs[note] == nil { refs[note] = CanvasRef() }
    }

    /// Closes only the tab. The note to the right is shown then, or else the one to the left.
    private func close(_ note: UUID) {
        let ids = tabs.map(\.id)
        let rest = ids.filter { $0 != note }
        let beside = side
        if note == side || note == open, side != nil { showBeside(nil) }
        if note == open {
            show(beside ?? (rest.isEmpty ? nil : rest[min(ids.firstIndex(of: note) ?? 0, rest.count - 1)]))
        }
        refs[note] = nil
        setTabs(rest)
    }

    private func rename(_ note: Note) {
        newTitle = note.title
        renaming = note
    }

    /// The title, the search and what can be added, on the sky.
    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                if folder != nil {
                    Button { folder = nil } label: { Label("모든 노트", systemImage: "chevron.left").modifier(HeaderIcon()) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.folders.first { $0.id == folder }?.name ?? "케미노트").font(.title.bold()).lineLimit(1)
                    Text("노트 \(folder == nil ? store.notes.count : store.notes(in: folder).count)개").font(.subheadline).opacity(0.7)
                }
                Spacer(minLength: 12)
                searchField
                Button { showingSettings = true } label: { Label("설정", systemImage: "gearshape").modifier(HeaderIcon()) }
            }
            HStack(spacing: 10) {
                Button { choosingPaper = true } label: {
                    Label("새 노트", systemImage: "square.and.pencil").modifier(HeaderButton(isMain: true))
                }
                .sheet(isPresented: $choosingPaper) {
                    PaperPicker(title: "새 노트 만들기", paper: nil, color: paperColor) { paperColor = $0 } onPick: { paper in
                        choosingPaper = false
                        show(store.add(paper, color: paperColor == Paper.white ? nil : paperColor, in: folder))
                    }
                    // Not white like the header around the button.
                    .foregroundStyle(Color.primary)
                }
                Button { importing = true } label: { Label("PDF 불러오기", systemImage: "doc.badge.plus").modifier(HeaderButton()) }
                if folder == nil {
                    Button { name(Folder(name: "")) } label: { Label("새 폴더", systemImage: "folder.badge.plus").modifier(HeaderButton()) }
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.headerHeight)
        // Goes on behind the round corners below.
        .background { Color.glass.padding(.bottom, -Self.corner) }
    }

    private static let headerHeight: CGFloat = 148
    private static let corner: CGFloat = 26

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").opacity(0.7)
            TextField("노트 검색", text: $query, prompt: Text("제목, 텍스트, 손글씨 검색").foregroundStyle(.white.opacity(0.6)))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .tint(.starlight)
                .accessibilityIdentifier("노트 검색")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Label("검색어 지우기", systemImage: "xmark.circle.fill").labelStyle(.iconOnly).opacity(0.7)
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: 320)
        .frame(height: 44)
        .background(.white.opacity(0.14), in: Capsule())
    }

    private var cards: some View {
        let isFiltered = !query.searchKey.isEmpty
        let notes = isFiltered
            ? store.notes.filter { $0.title.searchKey.contains(query.searchKey) || matches.contains($0.id) }
            : store.notes(in: folder)
        let folders = folder == nil && !isFiltered ? store.folders : []
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if isSearching { ProgressView("노트를 읽는 중").frame(maxWidth: .infinity) }
                if unread > 0 { Text("노트 \(unread)개는 손글씨를 읽지 못했습니다.").foregroundStyle(.red) }
                if !folders.isEmpty {
                    Text("폴더").font(.title3.bold())
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 16)], spacing: 16) {
                        ForEach(folders) { folderCard($0) }
                    }
                    .padding(.bottom, 14)
                }
                if !notes.isEmpty {
                    Text(isFiltered ? "검색 결과" : "노트").font(.title3.bold())
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 20, alignment: .top)], spacing: 20) {
                        ForEach(notes) { noteCard($0) }
                    }
                }
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if isFiltered {
                if notes.isEmpty, !isSearching { ContentUnavailableView.search(text: query) }
            } else if notes.isEmpty, folders.isEmpty {
                ContentUnavailableView("위에서 새 노트를 만드세요", systemImage: "pencil.and.scribble")
            }
        }
        .background(Color(hex: 0xF3F4FB))
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: Self.corner, topTrailingRadius: Self.corner))
        .ignoresSafeArea(edges: .bottom)
    }

    private var library: some View {
        VStack(spacing: 0) {
            header
            cards
        }
        .task(id: query) { await search() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .success(let file):
                if let id = store.importPDF(file, in: folder) { show(id) }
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
        Button { show(note.id, found: matches.contains(note.id)) } label: {
            VStack(alignment: .leading, spacing: 0) {
                PageThumbnail(thumbnails: Thumbnails(note: note), page: 0)
                    .frame(height: 180)
                    .padding(14)
                    .frame(maxWidth: .infinity)
                    .background(Color(hex: 0xE4E7F6))
                VStack(alignment: .leading, spacing: 3) {
                    Text(note.title.isEmpty ? "제목 없음" : note.title).font(.headline).lineLimit(1)
                    HStack {
                        Text(note.created, format: .dateTime.year().month().day())
                        Spacer(minLength: 4)
                        if note.pdfSize != nil { Text("PDF").fontWeight(.semibold).foregroundStyle(Color(hex: 0x5B4FA8)) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(12)
            }
            .modifier(CardLook())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("note")
        .contextMenu {
            Button("이름 변경", systemImage: "pencil") { rename(note) }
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
            HStack(spacing: 12) {
                Image(systemName: "folder.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(
                        LinearGradient(colors: [Color(hex: 0x7A63C0), Color(hex: 0x2B3F8F)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(folder.name).font(.headline).lineLimit(1)
                    Text("노트 \(store.notes(in: folder.id).count)개").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .modifier(CardLook())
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

/// A round button on the sky.
private struct HeaderIcon: ViewModifier {
    func body(content: Content) -> some View {
        content
            .labelStyle(.iconOnly)
            .font(.toolIcon)
            .frame(width: 44, height: 44)
            .background(.white.opacity(0.14), in: Circle())
            .contentShape(Circle())
    }
}

private struct HeaderButton: ViewModifier {
    var isMain = false

    func body(content: Content) -> some View {
        content
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isMain ? Color.night : .white)
            .padding(.horizontal, 18)
            .frame(height: 44)
            .background(isMain ? Color.starlight : .white.opacity(0.14), in: Capsule())
            .contentShape(Capsule())
    }
}

/// A white card on the list of notes.
private struct CardLook: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18)
        content
            .background(.white)
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.night.opacity(0.08), lineWidth: 1) }
            .shadow(color: Color.night.opacity(0.1), radius: 8, y: 4)
            .contentShape(shape)
            .contentShape(.contextMenuPreview, shape)
    }
}

extension Binding where Value == Bool {
    /// True while the optional holds a value; dismissing clears it.
    static func isPresent<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}
