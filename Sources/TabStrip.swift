import SwiftUI

extension Color {
    static let night = Color(hex: 0x141A42)
    static let starlight = Color(hex: 0xE4DEFF)
    /// Lies on the sky, and joins the chosen tab with the tools below it.
    static let glass = Color.white.opacity(0.1)
}

/// A night sky with the Milky Way, drawn behind the tabs and the tools.
struct NightSky: View {
    var body: some View {
        Canvas { context, size in
            let area = CGRect(origin: .zero, size: size)
            context.fill(Path(area), with: .linearGradient(
                Gradient(colors: [Color(hex: 0x0A0E2A), Color(hex: 0x16245C), Color(hex: 0x1B2E6B), Color(hex: 0x10173F)]),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))

            // The band of light rises slowly to the right.
            func band(_ part: Double) -> Double { size.height * (0.75 - 0.35 * part) }
            context.drawLayer { haze in
                haze.addFilter(.blur(radius: 22))
                for (part, width, color, opacity) in [
                    (0.12, 0.30, 0x5B4FA8, 0.35), (0.42, 0.34, 0x7A63C0, 0.40), (0.63, 0.22, 0xC08FCB, 0.45), (0.88, 0.30, 0x4F6FC4, 0.35)
                ] {
                    let (wide, high) = (size.width * width, size.height * 0.5)
                    haze.fill(
                        Path(ellipseIn: CGRect(x: size.width * part - wide / 2, y: band(part) - high / 2, width: wide, height: high)),
                        with: .color(Color(hex: color).opacity(opacity)))
                }
            }

            // The same stars every time it is drawn.
            var seed: UInt64 = 7
            func random() -> Double {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return Double(seed >> 33) / Double(1 << 31)
            }
            for index in 0..<Int(size.width / 3) {
                let x = random()
                // Every other star belongs to the band.
                let y = index.isMultiple(of: 2) ? random() * size.height : band(x) + (random() + random() - 1) * size.height * 0.35
                let brightness = pow(random(), 3)
                let radius = 0.3 + brightness * 0.6
                context.fill(
                    Path(ellipseIn: CGRect(x: x * size.width - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                    with: .color((index.isMultiple(of: 5) ? Color.starlight : .white).opacity(0.25 + brightness * 0.6)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The open notes, like the tabs of a web browser, with the list of all notes before them.
struct TabStrip: View {
    let tabs: [Note]
    /// The notes without a tab.
    let others: [Note]
    /// Nil while the list is shown.
    let open: UUID?
    /// The note beside it.
    let side: UUID?
    let onHome: () -> Void
    let onOpen: (UUID) -> Void
    let onClose: (UUID) -> Void
    let onRename: (Note) -> Void
    let onSide: (UUID?) -> Void

    static let height: CGFloat = 38
    private let shape = UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10)

    var body: some View {
        GeometryReader { area in
            let width = min(max((area.size.width - 110) / CGFloat(max(tabs.count, 1)) - 4, 150), 470)
            HStack(spacing: 4) {
                Button(action: onHome) {
                    Label("노트 목록", systemImage: "house")
                        .labelStyle(.iconOnly)
                        .frame(width: 58, height: 38)
                        .background(open == nil ? Color.glass : .clear, in: shape)
                        .contentShape(Rectangle())
                }
                .accessibilityAddTraits(open == nil ? .isSelected : [])
                ScrollViewReader { scroll in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(tabs) { tab($0).frame(width: width) }
                        }
                    }
                    .onChange(of: open, initial: true) { if let open { scroll.scrollTo(open) } }
                }
                if open != nil { sideButton }
            }
        }
        .frame(height: Self.height)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    /// Opens a second note beside the first one, or closes it again.
    @ViewBuilder private var sideButton: some View {
        if side != nil {
            Button { onSide(nil) } label: { sideLabel("나란히 보기 끝내기", "rectangle") }
        } else {
            Menu {
                Section("나란히 볼 노트") {
                    ForEach((tabs + others).filter { $0.id != open }) { note in
                        Button(note.title.isEmpty ? "제목 없음" : note.title, systemImage: note.pdfSize == nil ? "note" : "doc.richtext") {
                            onSide(note.id)
                        }
                    }
                }
            } label: {
                sideLabel("나란히 보기", "rectangle.split.2x1")
            }
            .disabled(tabs.count + others.count < 2)
        }
    }

    private func sideLabel(_ name: String, _ icon: String) -> some View {
        Label(name, systemImage: icon)
            .labelStyle(.iconOnly)
            .foregroundStyle(.white)
            .frame(width: 48, height: Self.height)
            .contentShape(Rectangle())
    }

    private func tab(_ note: Note) -> some View {
        let isOpen = note.id == open
        return HStack(spacing: 0) {
            Button { if isOpen { onRename(note) } else { onOpen(note.id) } } label: {
                HStack(spacing: 6) {
                    Text(note.title.isEmpty ? "제목 없음" : note.title).fontWeight(isOpen ? .semibold : .regular).lineLimit(1)
                    if isOpen { Image(systemName: "chevron.down").font(.caption2) }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 12)
                .frame(height: 38)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("tab")
            .accessibilityAddTraits(isOpen ? .isSelected : [])
            .accessibilityHint(isOpen ? "누르면 이름을 바꿉니다" : "")
            Button { onClose(note.id) } label: {
                Label("탭 닫기", systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .font(.caption)
                    .frame(width: 40, height: 38)
                    .contentShape(Rectangle())
            }
        }
        .foregroundStyle(.white.opacity(isOpen ? 1 : 0.7))
        // The chosen tab is open to the tools below it, the others are dark cards with an edge.
        .background(isOpen ? Color.glass : .black.opacity(0.35), in: shape)
        .overlay {
            if !isOpen { shape.strokeBorder(.white.opacity(0.22), lineWidth: 1) }
        }
        .overlay(alignment: .top) {
            if isOpen || note.id == side {
                Capsule().fill(Color.starlight.opacity(isOpen ? 1 : 0.5)).frame(height: 3).padding(.horizontal, 12)
            }
        }
    }
}

/// Makes the clock and the battery white above the dark tabs.
/// SwiftUI does that only for a visible navigation bar, so this answers for its root view controller.
struct LightStatusBar: UIViewRepresentable {
    final class Finder: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let root = window?.rootViewController else { return }
            let style: @convention(block) (UIViewController) -> Int = { _ in UIStatusBarStyle.lightContent.rawValue }
            let child: @convention(block) (UIViewController) -> UIViewController? = { _ in nil }
            replace(#selector(getter: UIViewController.preferredStatusBarStyle), of: root, with: unsafeBitCast(style, to: AnyObject.self))
            replace(#selector(getter: UIViewController.childForStatusBarStyle), of: root, with: unsafeBitCast(child, to: AnyObject.self))
            root.setNeedsStatusBarAppearanceUpdate()
        }

        private func replace(_ getter: Selector, of root: UIViewController, with answer: AnyObject) {
            guard let method = class_getInstanceMethod(UIViewController.self, getter) else { return }
            class_replaceMethod(type(of: root), getter, imp_implementationWithBlock(answer), method_getTypeEncoding(method))
        }
    }

    func makeUIView(context: Context) -> Finder { Finder() }
    func updateUIView(_ view: Finder, context: Context) {}
}
