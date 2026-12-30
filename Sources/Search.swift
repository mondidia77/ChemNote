import PencilKit
import SwiftUI
import Vision

/// One line of handwriting. The reader is often unsure, so every guess counts.
struct WrittenLine: Codable {
    var guesses: [String]
    var frame: CGRect
}

/// The handwriting of one page as it was read when it had these strokes.
private struct ReadPage: Codable {
    var key: [Int]
    var lines: [WrittenLine]
}

extension Note {
    /// Where the texts, the PDF and the handwriting contain the words, from top to bottom. Slow, so not for the main thread.
    func find(_ words: String) throws -> [CGRect] {
        let key = words.searchKey
        guard !key.isEmpty else { return [] }
        var found = formulas.filter { $0.text.searchKey.contains(key) }.compactMap { $0.layout?.frame ?? $0.area }
        if pdfSize != nil { found += PDFPages(url: pdfURL, order: pdfOrder)?.find(words) ?? [] }
        found += try handwriting().filter { $0.guesses.contains { $0.searchKey.contains(key) } }.map(\.frame)
        return found.sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
    }

    /// Reads the pages that changed since the last time.
    func handwriting() throws -> [WrittenLine] {
        let old = (try? Data(contentsOf: linesURL)).flatMap { try? JSONDecoder().decode([ReadPage].self, from: $0) } ?? []
        let pages = try pageFrames.compactMap { page -> ReadPage? in
            let strokes = drawing.strokes.filter { page.intersects($0.renderBounds) }
            guard !strokes.isEmpty else { return nil }
            let key = strokes.flatMap { stroke -> [Int] in
                let bounds = stroke.renderBounds
                let time = stroke.path.creationDate.timeIntervalSinceReferenceDate * 1000
                return [CGFloat(time), bounds.minX, bounds.minY, bounds.maxX, bounds.maxY].map { Int($0.rounded()) }
            }
            return try old.first { $0.key == key } ?? ReadPage(key: key, lines: readLines(strokes, on: page))
        }
        if pages.map(\.key) != old.map(\.key) {
            // Only saves time, without it the note is read again.
            try? JSONEncoder().encode(pages).write(to: linesURL, options: .atomic)
        }
        return pages.flatMap(\.lines)
    }
}

/// Reads handwriting on the device, nothing is sent anywhere. Slow, so not for the main thread.
/// `asSentences` prefers real words, which would spoil formulas.
private func readLines(_ strokes: [PKStroke], on page: CGRect = .infinite, asSentences: Bool = false) throws -> [WrittenLine] {
    let ink = strokes.reduce(CGRect.null) { $0.union($1.renderBounds) }
    let area = ink.insetBy(dx: -30, dy: -30).intersection(page)
    guard !area.isEmpty else { return [] }
    let picture = PKDrawing(strokes: strokes).ink(in: area, scale: min(2, 4000 / max(area.width, area.height)))
    let format = UIGraphicsImageRendererFormat()
    format.scale = picture.scale
    let whole = CGRect(origin: .zero, size: area.size)
    let white = UIGraphicsImageRenderer(size: area.size, format: format).image { context in
        UIColor.white.setFill()
        context.fill(whole)
        picture.draw(in: whole)
    }
    guard let image = white.cgImage else { return [] }
    let request = VNRecognizeTextRequest()
    request.recognitionLanguages = ["ko-KR", "en-US"]
    request.usesLanguageCorrection = asSentences
    // The default leaves out small writing on a full page.
    request.minimumTextHeight = 0.005
    try VNImageRequestHandler(cgImage: image).perform([request])
    return (request.results ?? []).map { line in
        let box = line.boundingBox
        return WrittenLine(guesses: line.topCandidates(5).map(\.string), frame: CGRect(
            x: area.minX + box.minX * area.width, y: area.minY + (1 - box.maxY) * area.height,
            width: box.width * area.width, height: box.height * area.height))
    }
}

/// The handwritten words and sentences, one string per line.
func readSentences(in ink: PKDrawing) throws -> [String] {
    joinedRows(try readLines(ink.strokes, asSentences: true))
}

/// Words far apart are read separately, so those beside each other are put together again.
func joinedRows(_ lines: [WrittenLine]) -> [String] {
    var rows: [[WrittenLine]] = []
    for line in lines.sorted(by: { $0.frame.midY < $1.frame.midY }) {
        if let last = rows.last?.last,
           abs(last.frame.midY - line.frame.midY) < min(last.frame.height, line.frame.height) / 2 {
            rows[rows.count - 1].append(line)
        } else {
            rows.append([line])
        }
    }
    return rows.map { row in
        row.sorted { $0.frame.minX < $1.frame.minX }.compactMap(\.guesses.first).joined(separator: " ")
    }
}

/// Finds words in the open note. The places are marked on the page.
struct FindBar: View {
    let note: Note
    @Binding var words: String
    @Binding var found: [CGRect]
    @Binding var current: Int
    let onShow: (CGRect) -> Void
    let onClose: () -> Void
    @State private var isReading = false
    @State private var failure: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("노트에서 찾기", text: $words)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($isFocused)
            if isReading {
                ProgressView().accessibilityLabel("필기 읽는 중")
            } else if let failure {
                Text(failure).font(.footnote).foregroundStyle(.red).lineLimit(1)
            } else if !words.searchKey.isEmpty {
                Text(found.isEmpty ? "결과 없음" : "\(current + 1)/\(found.count)").foregroundStyle(.secondary)
            }
            Button("이전 결과", systemImage: "chevron.up") { show(current - 1) }.disabled(found.isEmpty)
            Button("다음 결과", systemImage: "chevron.down") { show(current + 1) }.disabled(found.isEmpty)
            Button("찾기 끝내기", systemImage: "xmark", action: onClose)
        }
        .labelStyle(.iconOnly)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .onAppear { isFocused = words.isEmpty }
        .task(id: words) { await search() }
    }

    private func search() async {
        failure = nil
        found = []
        isReading = !words.searchKey.isEmpty
        // Waits until the typing stops.
        guard isReading, (try? await Task.sleep(for: .seconds(0.4))) != nil else { return }
        let (note, wanted) = (self.note, self.words)
        let result = await Task.detached { Result { try note.find(wanted) } }.value
        guard !Task.isCancelled else { return }
        isReading = false
        switch result {
        case .success(let places): found = places
        case .failure(let error): failure = error.localizedDescription
        }
        show(0)
    }

    private func show(_ index: Int) {
        guard !found.isEmpty else { return }
        current = (index + found.count) % found.count
        onShow(found[current])
    }
}
