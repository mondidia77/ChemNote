import SwiftUI
import PencilKit

/// The result of one conversion, one line of text per handwritten line.
struct Formula: Codable, Identifiable {
    var id = UUID()
    var text: String
    /// Where the handwriting was. Nil for typed texts and in notes saved before replacing existed.
    var area: CGRect?
    /// The handwriting this text replaced on the page. Nil while the handwriting is still there, empty for typed texts.
    var ink: PKDrawing?
    /// Set once the user moves or resizes the text. Until then both follow `area`.
    var origin: CGPoint?
    var fontSize: CGFloat?
    /// PostScript name of the chosen font, or nil for the system font.
    var fontName: String?
    /// Where typed text starts a new line. Converted text keeps the lines of the handwriting.
    var wrapWidth: CGFloat?

    /// A typed text that was left empty, which nobody could see or find.
    var isBlankTyping: Bool { ink != nil && area == nil && text.allSatisfy(\.isWhitespace) }

    func font(size: CGFloat) -> UIFont {
        fontName.flatMap { UIFont(name: $0, size: size) } ?? .systemFont(ofSize: size)
    }

    /// Where the text sits on the page and how large it is, or nil while the handwriting is shown.
    var layout: (frame: CGRect, fontSize: CGFloat)? {
        guard ink != nil, let area = area ?? origin.map({ CGRect(origin: $0, size: .zero) }) else { return nil }
        func measure(_ size: CGFloat) -> CGSize {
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

    mutating func moveText(by distance: CGSize, on page: CGSize) {
        guard let frame = layout?.frame else { return }
        // Keeps a corner of the text on the page, so it can always be grabbed again.
        origin = CGPoint(
            x: min(max(frame.minX + distance.width, 0), page.width - 40),
            y: min(max(frame.minY + distance.height, 0), page.height - 40)
        )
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

/// The single long page of notes made before there were pages.
let notePageSize = CGSize(width: 1400, height: 4000)

struct Note: Codable, Identifiable {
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

    var size: CGSize {
        if let pdfSize { return pdfSize }
        guard let pageCount else { return notePageSize }
        return CGSize(
            width: notePageSize.width, height: CGFloat(pageCount) * (Paper.pageHeight + Paper.gap) - Paper.gap)
    }

    /// Only an empty page can be removed, so nothing written is lost.
    var canRemoveLastPage: Bool {
        guard let pageCount, pageCount > 1 else { return false }
        let top = size.height - Paper.pageHeight
        return !drawing.strokes.contains { $0.renderBounds.maxY > top }
            && !formulas.contains { max($0.layout?.frame.maxY ?? 0, $0.area?.maxY ?? 0) > top }
    }

    /// Kept outside the JSON file, which is rewritten after every stroke.
    var pdfURL: URL { .documentsDirectory.appending(path: "\(id.uuidString).pdf") }

    /// Swaps the handwriting for the text. The strokes are kept so they can be restored.
    mutating func placeText(_ id: UUID) {
        guard let index = formulas.firstIndex(where: { $0.id == id }),
              formulas[index].ink == nil, let area = formulas[index].area else { return }
        // Judged by the middle, so a neighbour that only touches the edge stays.
        let isInside = { (stroke: PKStroke) in
            area.contains(CGPoint(x: stroke.renderBounds.midX, y: stroke.renderBounds.midY))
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

/// One JSON file per note in Documents. Used from the main thread only.
@Observable
final class NoteStore {
    var notes: [Note] = []
    var error: String?

    init() {
        #if DEBUG
        // Lets the UI test start with a prepared note.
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
    }

    func add(_ paper: Paper = .plain) -> UUID {
        let note = Note(pageCount: 1, paper: paper)
        notes.insert(note, at: 0)
        save(note)
        return note.id
    }

    /// Makes a new note with the PDF as its background. Returns nil and sets `error` when it cannot be read.
    func importPDF(_ file: URL) -> UUID? {
        // Files picked outside the app can only be read between these calls.
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        var note = Note(title: file.deletingPathExtension().lastPathComponent)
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
            if note.pdfSize != nil { try? FileManager.default.removeItem(at: note.pdfURL) }
            notes.removeAll { $0.id == note.id }
        } catch {
            self.error = error.localizedDescription
        }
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
