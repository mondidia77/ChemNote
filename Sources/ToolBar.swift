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

    var presets: [(name: String, color: Int)] {
        kind == .highlighter
            ? [("노랑", 0xFFD60A), ("초록", 0x30D158), ("분홍", 0xFF6FAE), ("하늘", 0x64D2FF)]
            : [("검정", 0x000000), ("파랑", 0x0A5CFF), ("빨강", 0xE5202B), ("초록", 0x1E8E3E)]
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

/// The strip above the page: undo, the tools, and the options of the current tool.
struct ToolBar: View {
    @Binding var settings: ToolSettings
    let ref: CanvasRef
    let isPDF: Bool
    @Binding var tapes: [Tape]?
    @State private var showingOptions = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                HStack(spacing: 4) { tools }.padding(.leading, 12)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) { choices }.padding(.trailing, 12)
                }
                .frame(minWidth: 120, idealWidth: 120, maxWidth: .infinity)
                // The choices of another tool start from their beginning.
                .id(settings.kind)
            }
            // In a narrow window the tools alone are too wide, so everything scrolls.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    tools
                    choices
                }
                .padding(.horizontal, 12)
            }
        }
        .padding(.vertical, 4)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    /// Stay in place while the choices beside them scroll.
    @ViewBuilder private var tools: some View {
        iconButton("실행 취소", "arrow.uturn.backward") { ref.view?.undoManager?.undo() }
        iconButton("다시 실행", "arrow.uturn.forward") { ref.view?.undoManager?.redo() }
        separator
        ForEach(ToolSettings.Kind.allCases.filter { $0 != .select }, id: \.self) { kind in
            toolButton(kind)
        }
        separator
    }

    @ViewBuilder private var choices: some View {
        if isPDF {
            toolButton(.select)
            if settings.kind != .text { separator }
        }
        switch settings.kind {
        case .read:
            hint("글자를 길게 누르면 선택됩니다. 펜슬을 대거나 펜을 고르면 쓸 수 있습니다.")
        case .pen, .highlighter:
            colors
            separator
            widths
        case .shape:
            colors
            separator
            widths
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
        case .select:
            hint("읽기에서 선택되지 않는 스캔한 글자 위를 끄세요. 글자를 읽는 데 몇 초 걸립니다.")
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

    private func toolButton(_ kind: ToolSettings.Kind) -> some View {
        let isOn = settings.kind == kind
        return button(kind.name, isOn: isOn) {
            if isOn, kind.hasOptions { showingOptions = true } else { settings.kind = kind }
        } label: {
            if let icon = kind.icon {
                Image(systemName: kind == .lasso && settings.lassoIsRectangle ? "rectangle.dashed" : icon).font(.title3)
            } else if kind == .highlighter {
                PenIcon(type: .marker, color: Color(hex: settings.highlighterColor))
            } else {
                PenIcon(type: PKInk.InkType(rawValue: settings.penType) ?? .pen, color: Color(hex: settings.penColor))
            }
        }
        .accessibilityHint(isOn && kind.hasOptions ? "한 번 더 누르면 종류를 고릅니다" : "")
        .popover(isPresented: Binding(get: { showingOptions && isOn }, set: { showingOptions = $0 })) {
            Group {
                switch kind {
                case .lasso: lassoOptions
                case .shape: shapeOptions
                default: options
                }
            }
            .presentationCompactAdaptation(.popover)
        }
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
        ForEach(settings.presets, id: \.color) { preset in
            let isOn = settings.color == preset.color
            Button { settings.color = preset.color } label: {
                Circle()
                    .fill(Color(hex: preset.color))
                    .frame(width: 24, height: 24)
                    .padding(4)
                    .overlay { if isOn { Circle().stroke(Color.accentColor, lineWidth: 2) } }
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(preset.name)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
        ColorPicker("다른 색", selection: Binding(
            get: { Color(hex: settings.color) },
            set: { settings.color = $0.hex }
        ), supportsOpacity: false)
        .labelsHidden()
        .frame(width: 40, height: 44)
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
                        .fill(Color(hex: settings.color))
                        .stroke(.primary.opacity(0.3), lineWidth: 0.5)
                        .frame(width: 24, height: min(max(settings.points(at: index), 1.5), 18))
                }
            }
        }
    }

    private func iconButton(_ name: String, _ icon: String, action: @escaping () -> Void) -> some View {
        button(name, isOn: false, action: action) { Image(systemName: icon).font(.title3) }
    }

    private func button(
        _ name: String, isOn: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> some View
    ) -> some View {
        Button(action: action) {
            label()
                .foregroundStyle(isOn ? Color.accentColor : .primary)
                .frame(width: 44, height: 40)
                .background(isOn ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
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
