import SwiftUI

/// Shows the kinds of paper in a color that is chosen above them.
struct PaperPicker: View {
    let title: String
    /// The paper of the note, or nil for a new note.
    let paper: Paper?
    let color: Int
    let onColor: (Int) -> Void
    let onPick: (Paper) -> Void
    @State private var showingColors = false
    @State private var own: Int?
    @Environment(\.dismiss) private var dismiss

    private var isOwn: Bool { !Paper.colors.contains { $0.color == color } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("배경색").font(.headline)
                    HStack(spacing: 20) {
                        ForEach(Paper.colors, id: \.color) { name, color in
                            Button { onColor(color) } label: {
                                swatch(name, isOn: self.color == color) {
                                    Circle().fill(Color(hex: color)).stroke(Color(.systemGray3), lineWidth: 1)
                                }
                            }
                            .accessibilityAddTraits(self.color == color ? .isSelected : [])
                        }
                        Button { showingColors = true } label: {
                            swatch("직접 고르기", isOn: isOwn) {
                                Circle()
                                    .fill(isOwn ? Color(hex: color) : .clear)
                                    .strokeBorder(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center), lineWidth: 5)
                            }
                        }
                        .accessibilityAddTraits(isOwn ? .isSelected : [])
                        .popover(isPresented: $showingColors) {
                            ColorPane(color: color) { own = $0 } onDone: { showingColors = false }
                                .frame(width: 375, height: 550)
                                .presentationCompactAdaptation(.popover)
                                // Once, because a change can recolor all of the writing.
                                .onDisappear {
                                    if let own { onColor(own) }
                                    own = nil
                                }
                        }
                    }
                    Text("템플릿").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 20)], spacing: 20) {
                        ForEach(Paper.allCases, id: \.self) { paper in
                            let isOn = paper == self.paper
                            Button { onPick(paper) } label: {
                                VStack(spacing: 8) {
                                    picture(of: paper)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 6)
                                                .strokeBorder(isOn ? Color.accentColor : Color(.systemGray4), lineWidth: isOn ? 3 : 1)
                                        }
                                    Text(paper.name).font(.footnote)
                                }
                            }
                            .accessibilityLabel(paper.name)
                            .accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(24)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("닫기") { dismiss() } }
        }
    }

    private func swatch(_ name: String, isOn: Bool, @ViewBuilder _ circle: () -> some View) -> some View {
        VStack(spacing: 6) {
            circle()
                .frame(width: 40, height: 40)
                .padding(4)
                .overlay { if isOn { Circle().strokeBorder(Color.accentColor, lineWidth: 3) } }
            Text(name).font(.footnote)
        }
        .contentShape(Rectangle())
    }

    private func picture(of paper: Paper) -> some View {
        let page = CGSize(width: notePageSize.width, height: Paper.pageHeight)
        let color = own ?? color
        return Canvas { context, size in
            context.withCGContext { context in
                let scale = size.width / page.width
                context.scaleBy(x: scale, y: scale)
                paper.draw(CGRect(origin: .zero, size: page), in: context, size: page, pageCount: 1, color: color, line: 0.5 / scale)
            }
        }
        .aspectRatio(page.width / page.height, contentMode: .fit)
    }
}
