import SwiftUI
import PencilKit

/// The chosen writing tool. Kept for the next note and the next launch.
struct ToolSettings: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case read, pen, highlighter, eraser, lasso, shape, structure, text, tape, select

        var name: String {
            switch self {
            case .read: "읽기"
            case .pen: "펜"
            case .highlighter: "형광펜"
            case .eraser: "지우개"
            case .lasso: "올가미"
            case .shape: "도형"
            case .structure: "구조식 그리기"
            case .text: "텍스트"
            case .tape: "가림 테이프"
            case .select: "스캔 글자 선택"
            }
        }

        /// Nil for the tools drawn by `PenIcon`.
        var icon: String? {
            switch self {
            case .read: "book"
            case .pen, .highlighter: nil
            case .eraser: "eraser"
            case .lasso: "lasso"
            case .shape: "square.on.circle"
            case .structure: "hexagon"
            case .text: "character.cursor.ibeam"
            case .tape: "eye.slash"
            case .select: "text.viewfinder"
            }
        }

        /// Whether tapping the chosen tool again shows more to choose from.
        var hasOptions: Bool { [.pen, .highlighter, .eraser, .lasso, .shape].contains(self) }
    }

    static let pens: [(name: String, type: PKInk.InkType)] = [
        ("펜", .pen), ("볼펜", .monoline), ("만년필", .fountainPen), ("연필", .pencil)
    ]
    static let widthNames = ["가늘게", "보통", "굵게"]
    /// PencilKit makes every eraser between 16.4 and 80.4 points wide.
    static let eraserRange: ClosedRange<CGFloat> = 17...80

    var kind = Kind.pen
    var penType = PKInk.InkType.pen.rawValue
    var penColor = 0x000000
    var penWidth = 1
    var highlighterColor = 0xFFD60A
    var highlighterWidth = 1
    /// The colors to choose from with one tap.
    var penColors = [0x000000, 0x0A5CFF, 0xE5202B, 0x1E8E3E]
    var highlighterColors = [0xFFD60A, 0x30D158, 0xFF6FAE, 0x64D2FF]
    /// The three widths to choose from, as multiples of the ink's default width.
    var penWidths = [0.6, 1, 2.2]
    var highlighterWidths = [0.6, 1, 2.2]
    var eraserWidth = 1
    /// In points of the page.
    var eraserWidths = [17.0, 24, 60]
    var erasesStrokes = true
    var lassoIsRectangle = false
    var shape = ShapeKind.hexagon

    /// Color and width of the current tool. Only used for the pen and the highlighter.
    var color: Int {
        get { kind == .highlighter ? highlighterColor : penColor }
        set { if kind == .highlighter { highlighterColor = newValue } else { penColor = newValue } }
    }
    var width: Int {
        get { kind == .eraser ? eraserWidth : kind == .highlighter ? highlighterWidth : penWidth }
        set {
            switch kind {
            case .eraser: eraserWidth = newValue
            case .highlighter: highlighterWidth = newValue
            default: penWidth = newValue
            }
        }
    }
    var inkType: PKInk.InkType {
        kind == .highlighter ? .marker : PKInk.InkType(rawValue: penType) ?? .pen
    }
    /// The chosen width in points.
    var points: CGFloat {
        get { points(at: width) }
        set {
            if kind == .eraser { return eraserWidths[width] = Double(newValue) }
            let factor = Double(newValue / inkType.defaultWidth)
            if kind == .highlighter { highlighterWidths[width] = factor } else { penWidths[width] = factor }
        }
    }

    var widthRange: ClosedRange<CGFloat> { kind == .eraser ? Self.eraserRange : inkType.validWidthRange }

    func points(at index: Int) -> CGFloat {
        if kind == .eraser { return CGFloat(eraserWidths[index]) }
        let factor = (kind == .highlighter ? highlighterWidths : penWidths)[index]
        let range = inkType.validWidthRange
        return min(max(inkType.defaultWidth * factor, range.lowerBound), range.upperBound)
    }

    var presets: [Int] {
        get { kind == .highlighter ? highlighterColors : penColors }
        set { if kind == .highlighter { highlighterColors = newValue } else { penColors = newValue } }
    }

    static func name(of color: Int) -> String {
        let names = [
            0xFFD60A: "노랑", 0x30D158: "초록", 0xFF6FAE: "분홍", 0x64D2FF: "하늘",
            0x000000: "검정", 0x0A5CFF: "파랑", 0xE5202B: "빨강", 0x1E8E3E: "초록"
        ]
        return names[color] ?? String(format: "내 색 %06X", color)
    }

    var tool: PKTool {
        switch kind {
        case .pen, .highlighter: inkingTool
        // As wide as its mark, however the Pencil is held. The canvas does not erase whole strokes, because it knows no width for that.
        case .eraser: erasesStrokes ? PKEraserTool(.vector) : PKEraserTool(.fixedWidthBitmap, width: points)
        // The canvas does not draw with these.
        case .read, .lasso, .shape, .structure, .text, .tape, .select: PKLassoTool()
        }
    }

    /// The highlighter, or else the pen, which shapes are made with too.
    var inkingTool: PKInkingTool {
        // The ink lies above an imported PDF, whose text must stay readable under the highlighter.
        PKInkingTool(
            inkType, color: UIColor(Color(hex: color)).withAlphaComponent(kind == .highlighter ? 0.4 : 1), width: points)
    }

    static func load() -> ToolSettings {
        UserDefaults.standard.data(forKey: "tools").flatMap(decode) ?? ToolSettings()
    }

    /// Settings saved by an older version lack the newer values, which then get their defaults.
    static func decode(_ data: Data) -> ToolSettings? {
        guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defaults = try? JSONEncoder().encode(ToolSettings()),
              let all = try? JSONSerialization.jsonObject(with: defaults) as? [String: Any],
              let merged = try? JSONSerialization.data(withJSONObject: all.merging(saved) { $1 }) else { return nil }
        return try? JSONDecoder().decode(ToolSettings.self, from: merged)
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "tools")
    }
}

extension Color {
    init(hex: Int) {
        self.init(
            red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    var hex: Int {
        var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: nil)
        // Colors outside sRGB have components outside 0...1.
        let bytes = [red, green, blue].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return bytes[0] << 16 | bytes[1] << 8 | bytes[2]
    }
}

/// The buttons at both ends of the tool bar.
struct BarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3)
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

let toolBarHeight: CGFloat = 50

/// The tools, and below them undo and the options of the current tool.
struct ToolBar<Leading: View, Trailing: View>: View {
    @Binding var settings: ToolSettings
    let ref: CanvasRef
    let isPDF: Bool
    @Binding var tapes: [Tape]?
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing
    @State private var showingOptions = false
    @State private var showingColor = false

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                bar
                ScrollView(.horizontal, showsIndicators: false) { bar }
            }
            .background(Color.glass)
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    iconButton("실행 취소", "arrow.uturn.backward") { ref.view?.undoManager?.undo() }
                    iconButton("다시 실행", "arrow.uturn.forward") { ref.view?.undoManager?.redo() }
                }
                .modifier(OptionsBox())
                Spacer(minLength: 0)
                if settings.kind != .text {
                    HStack(spacing: 4) {
                        if isWriting { writingTools }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 4) { choices }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 4) { choices }
                            }
                            // The choices of another tool start from their beginning.
                            .id(settings.kind)
                        }
                    }
                    .modifier(OptionsBox())
                    .layoutPriority(1)
                }
                Spacer(minLength: 0)
                // As wide as undo on the other side, where there is room.
                Color.clear.frame(maxWidth: 100, maxHeight: 1)
            }
            .padding(.horizontal, 10)
            .frame(height: 56)
            .background(Color(.systemGray5))
        }
    }

    /// The pen stands for everything that is chosen beside it below the bar.
    private var isWriting: Bool { [.pen, .highlighter, .tape].contains(settings.kind) }

    private var bar: some View {
        HStack(spacing: 4) {
            HStack(spacing: 4) {
                leading
                toolButton(.read)
                if isPDF { toolButton(.select) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                toolButton(.lasso)
                Rectangle().fill(.white.opacity(0.25)).frame(width: 1, height: 24)
                button("펜", isOn: isWriting, isInBar: true) { choosePen() } label: {
                    penIcon(settings.kind == .highlighter ? .highlighter : .pen)
                }
                ForEach([ToolSettings.Kind.eraser, .text, .shape, .structure], id: \.self) { toolButton($0) }
            }
            HStack(spacing: 4) { trailing }
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .buttonStyle(BarButtonStyle())
        .padding(.horizontal, 8)
        .frame(height: toolBarHeight)
    }

    /// Stay in place while the choices beside them scroll.
    @ViewBuilder private var writingTools: some View {
        let isPen = settings.kind == .pen
        button("펜 종류", isOn: isPen) { choosePen() } label: {
            HStack(spacing: 2) {
                penIcon(.pen)
                if isPen { Image(systemName: "chevron.down").font(.caption2) }
            }
        }
        .popover(isPresented: optionsShown(for: .pen)) { lightPopover { options } }
        toolButton(.highlighter, isInBar: false)
        toolButton(.tape, isInBar: false)
        separator
    }

    private func choosePen() {
        if settings.kind == .pen { showingOptions = true } else { settings.kind = .pen }
    }

    @ViewBuilder private var choices: some View {
        switch settings.kind {
        case .read, .select:
            hint(settings.kind == .read
                ? "글자를 길게 누르면 선택됩니다. 펜슬을 대거나 펜을 고르면 쓸 수 있습니다."
                : "읽기에서 선택되지 않는 스캔한 글자 위를 끄세요. 글자를 읽는 데 몇 초 걸립니다.")
        case .pen, .highlighter:
            widths
            separator
            colors
        case .shape:
            widths
            separator
            colors
            separator
            hint("누르면 \(settings.shape.name) 도형이 놓이고, 끌면 원하는 크기로 그려집니다. 도형 버튼을 한 번 더 누르면 종류를 고릅니다.")
        case .eraser:
            Picker("지우개 방식", selection: $settings.erasesStrokes) {
                Text("획 단위").tag(true)
                Text("문지른 만큼").tag(false)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            separator
            widths
        case .structure:
            hint("빈 곳을 누르거나 선을 그으면 구조식을 새로 그리고, 구조식을 누르면 편집합니다.")
        case .lasso:
            hint("감싸면 변환·캡처·복사 메뉴가 나오고, 빈 곳을 길게 누르면 붙여넣습니다. 올가미를 한 번 더 누르면 모양을 고릅니다.")
        case .text:
            EmptyView()
        case .tape:
            Button("모두 가리기") { hideTapes(true) }.disabled(tapes?.contains { !$0.isHiding } != true)
            Button("모두 보기") { hideTapes(false) }.disabled(tapes?.contains(where: \.isHiding) != true)
            hint("끌면 테이프가 붙고, 테이프를 누르면 보였다 가려집니다. 지우개로 누르면 떼어집니다.")
        }
    }

    private func hideTapes(_ isHiding: Bool) {
        tapes = tapes?.map { Tape(id: $0.id, frame: $0.frame, isHiding: isHiding) }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary)
    }

    private var separator: some View {
        Divider().frame(height: 24).padding(.horizontal, 6)
    }

    @ViewBuilder private func penIcon(_ kind: ToolSettings.Kind) -> some View {
        if kind == .highlighter {
            PenIcon(type: .marker, color: Color(hex: settings.highlighterColor))
        } else {
            PenIcon(type: PKInk.InkType(rawValue: settings.penType) ?? .pen, color: Color(hex: settings.penColor))
        }
    }

    private func toolButton(_ kind: ToolSettings.Kind, isInBar: Bool = true) -> some View {
        let isOn = settings.kind == kind
        return button(kind.name, isOn: isOn, isInBar: isInBar) {
            if isOn, kind.hasOptions { showingOptions = true } else { settings.kind = kind }
        } label: {
            if let icon = kind.icon {
                Image(systemName: kind == .lasso && settings.lassoIsRectangle ? "rectangle.dashed" : icon).font(.title3)
            } else {
                penIcon(kind)
            }
        }
        .accessibilityHint(isOn && kind.hasOptions ? "한 번 더 누르면 종류를 고릅니다" : "")
        .popover(isPresented: optionsShown(for: kind)) {
            lightPopover {
                switch kind {
                case .lasso: lassoOptions
                case .shape: shapeOptions
                default: options
                }
            }
        }
    }

    private func optionsShown(for kind: ToolSettings.Kind) -> Binding<Bool> {
        Binding(get: { showingOptions && settings.kind == kind }, set: { showingOptions = $0 })
    }

    /// Light again, also when it belongs to the dark options.
    private func lightPopover(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .environment(\.colorScheme, .light)
            .tint(.accentColor)
            .presentationCompactAdaptation(.popover)
    }

    private var lassoOptions: some View {
        Picker("올가미 모양", selection: $settings.lassoIsRectangle) {
            Text("자유형").tag(false)
            Text("사각형").tag(true)
        }
        .pickerStyle(.segmented)
        .padding(20)
        .frame(width: 260)
    }

    private var shapeOptions: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(76)), count: 4), spacing: 8) {
            ForEach(ShapeKind.allCases, id: \.self) { shape in
                let isOn = settings.shape == shape
                Button {
                    settings.shape = shape
                    showingOptions = false
                } label: {
                    VStack(spacing: 6) {
                        Path { path in
                            for part in shape.shapes(at: CGPoint(x: 16, y: 16), size: 28, on: CGSize(width: 32, height: 32)) {
                                path.addLines(part.points)
                            }
                        }
                        .stroke(Color(hex: settings.penColor), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                        .frame(width: 32, height: 32)
                        Text(shape.name).font(.footnote)
                    }
                    .frame(width: 76, height: 72)
                    .background(isOn ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(16)
    }

    /// Kind of pen and width, shown when the chosen pen or highlighter is tapped again.
    private var options: some View {
        VStack(spacing: 16) {
            if settings.kind == .pen {
                HStack(spacing: 8) {
                    ForEach(ToolSettings.pens, id: \.type.rawValue) { pen in
                        let isOn = settings.penType == pen.type.rawValue
                        Button { settings.penType = pen.type.rawValue } label: {
                            VStack(spacing: 6) {
                                PenIcon(type: pen.type, color: Color(hex: settings.penColor))
                                Text(pen.name).font(.footnote)
                            }
                            .frame(width: 64, height: 72)
                            .background(isOn ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
            }
            HStack {
                Text("두께")
                Spacer()
                Text("\(settings.points, format: .number.precision(.fractionLength(1))) pt").monospacedDigit()
            }
            Capsule()
                .fill(settings.kind == .eraser ? .gray : Color(hex: settings.color))
                .frame(height: settings.points)
                .frame(height: settings.widthRange.upperBound)
            Slider(value: $settings.points, in: settings.widthRange) { Text("두께") }
        }
        .padding(20)
        .frame(width: 320)
    }

    @ViewBuilder private var colors: some View {
        ForEach(settings.presets, id: \.self) { color in
            let isOn = settings.color == color
            Button { if isOn { showingColor = true } else { settings.color = color } } label: {
                Circle()
                    .fill(Color(hex: color))
                    .stroke(.white.opacity(0.35), lineWidth: 1)
                    .frame(width: 24, height: 24)
                    .overlay {
                        if isOn {
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.white).shadow(radius: 1)
                        }
                    }
                    .padding(5)
                    .background(isOn ? Color.white.opacity(0.3) : .clear, in: Circle())
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ToolSettings.name(of: color))
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .accessibilityHint(isOn ? "한 번 더 누르면 바로가기에서 지울 수 있습니다" : "")
            .popover(isPresented: Binding(get: { showingColor && isOn }, set: { showingColor = $0 })) {
                lightPopover {
                    Button("바로가기에서 삭제", systemImage: "trash", role: .destructive) {
                        showingColor = false
                        settings.presets.removeAll { $0 == color }
                    }
                    .disabled(settings.presets.count == 1)
                    .padding(20)
                }
            }
        }
        ColorPicker("다른 색", selection: Binding(
            get: { Color(hex: settings.color) },
            set: { settings.color = $0.hex }
        ), supportsOpacity: false)
        .labelsHidden()
        .frame(width: 40, height: 44)
        if !settings.presets.contains(settings.color) {
            Button("바로가기에 추가", systemImage: "plus") { settings.presets.append(settings.color) }
                .labelStyle(.titleAndIcon)
                .font(.footnote)
                .buttonStyle(.bordered)
                .tint(.white)
                .fixedSize()
        }
    }

    private var widths: some View {
        ForEach(ToolSettings.widthNames.indices, id: \.self) { index in
            let isOn = settings.width == index
            button(ToolSettings.widthNames[index], isOn: isOn) {
                // The options of the shapes are their kinds.
                if !isOn { settings.width = index } else if settings.kind != .shape { showingOptions = true }
            } label: {
                if settings.kind == .eraser {
                    let size = min(max(settings.points(at: index) / 3, 4), 24)
                    Circle().stroke(lineWidth: 1.5).frame(width: size, height: size)
                } else {
                    Capsule()
                        .fill(.white)
                        .frame(width: 24, height: min(max(settings.points(at: index), 1.5), 18))
                }
            }
        }
    }

    private func iconButton(_ name: String, _ icon: String, action: @escaping () -> Void) -> some View {
        button(name, isOn: false, action: action) { Image(systemName: icon).font(.title3) }
    }

    /// In the bar the chosen tool is light, in the options below it a little lighter than its dark surroundings.
    private func button(
        _ name: String, isOn: Bool, isInBar: Bool = false, action: @escaping () -> Void, @ViewBuilder label: () -> some View
    ) -> some View {
        Button(action: action) {
            label()
                .foregroundStyle(isInBar && isOn ? Color.night : .white)
                // The outline of the pens is then visible too.
                .environment(\.colorScheme, isInBar && isOn ? .light : .dark)
                .frame(minWidth: 44, minHeight: 40)
                .background(isOn ? (isInBar ? Color.starlight : .white.opacity(0.22)) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The dark, rounded box around the options of a tool.
private struct OptionsBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 6)
            .frame(height: 46)
            .background(Color.night, in: RoundedRectangle(cornerRadius: 16))
            .environment(\.colorScheme, .dark)
            .tint(.starlight)
    }
}

/// A pen, tip up, in the color it writes in.
struct PenIcon: View {
    let type: PKInk.InkType
    let color: Color

    var body: some View {
        Canvas { context, size in
            var canvas = context
            canvas.scaleBy(x: size.width / 24, y: size.height / 36)
            func draw(_ path: Path, _ fill: Color) {
                canvas.fill(path, with: .color(fill))
                canvas.stroke(path, with: .color(Color(.label)), lineWidth: 1.2)
            }
            func shape(_ points: (Double, Double)...) -> Path {
                Path {
                    $0.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
                    $0.closeSubpath()
                }
            }
            let paper = Color(.systemBackground)
            switch type {
            case .marker:
                draw(shape((8, 6), (16, 1), (16, 9), (8, 9)), color)
                draw(shape((3, 16), (7, 9), (17, 9), (21, 16)), paper)
            case .monoline:
                draw(shape((10.8, 1), (13.2, 1), (13.2, 7), (10.8, 7)), color)
                draw(shape((6, 16), (9.5, 6), (14.5, 6), (18, 16)), paper)
            case .fountainPen:
                draw(shape((12, 1), (17.5, 11), (15.5, 16), (8.5, 16), (6.5, 11)), color)
                canvas.stroke(Path { $0.addLines([CGPoint(x: 12, y: 3), CGPoint(x: 12, y: 11)]) }, with: .color(.white), lineWidth: 1)
                canvas.fill(Path(ellipseIn: CGRect(x: 10.7, y: 10, width: 2.6, height: 2.6)), with: .color(.white))
            case .pencil:
                draw(shape((6, 16), (12, 1), (18, 16)), Color(hex: 0xF0CFA0))
                draw(shape((9.6, 7), (12, 1), (14.4, 7)), color)
            default:
                draw(shape((6, 16), (10.5, 2), (13.5, 2), (18, 16)), color)
            }
            let edge: Double = type == .marker ? 3 : 6
            // Runs past the bottom, where the icon is cut off.
            draw(Path(CGRect(x: edge, y: 16, width: 24 - edge * 2, height: 24)), color)
            draw(Path(CGRect(x: edge, y: 16, width: 24 - edge * 2, height: 4)), paper)
        }
        .frame(width: 24, height: 36)
        .clipped()
    }
}
