import SwiftUI
import PencilKit

/// The chosen writing tool. Kept for the next note and the next launch.
struct ToolSettings: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case read, pen, highlighter, eraser, lasso, shape, structure, text, tape, select, sticky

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
            case .sticky: "포스트잇"
            }
        }

        var icon: String {
            switch self {
            case .read: "book"
            case .pen, .highlighter: "pencil.tip"
            case .eraser: "eraser"
            case .lasso: "lasso"
            case .shape: "square.on.circle"
            case .structure: "hexagon"
            case .text: "character.cursor.ibeam"
            // Has a drawing of its own, `TapeIcon`.
            case .tape: ""
            case .select: "text.viewfinder"
            case .sticky: "note.text"
            }
        }

        /// Whether tapping the chosen tool again shows more to choose from.
        var hasOptions: Bool { [.eraser, .lasso, .shape].contains(self) }
    }

    static let pens: [(name: String, type: PKInk.InkType)] = [
        ("펜", .pen), ("볼펜", .monoline), ("만년필", .fountainPen), ("연필", .pencil), ("형광펜", .marker)
    ]
    static let widthNames = ["가늘게", "보통", "굵게"]
    /// PencilKit makes every eraser between 16.4 and 80.4 points wide.
    static let eraserRange: ClosedRange<CGFloat> = 17...80

    var kind = Kind.pen {
        didSet {
            if kind == .pen { usesHighlighter = false } else if kind == .highlighter { usesHighlighter = true }
        }
    }
    var penType = PKInk.InkType.pen.rawValue
    var penColor = 0x000000
    var penWidth = 1
    /// Whether the pen was last used as a highlighter.
    var usesHighlighter = false
    var highlighterColor = 0xFFD60A
    var highlighterWidth = 1
    /// The colors to choose from with one tap.
    var penColors = [0x000000, 0x0A5CFF, 0xE5202B, 0x1E8E3E]
    /// Whether the note has dark paper, on which the pen has other colors. Black is for the sticky notes there.
    var onDark = false
    var darkPenColor = 0xFFFFFF
    var darkPenColors = [0xFFFFFF, 0x5AA9FF, 0xFF6961, 0x5FD38D, 0x000000]
    var highlighterColors = [0xFFD60A, 0x30D158, 0xFF6FAE, 0x64D2FF]
    /// The three widths to choose from, as multiples of the ink's default width.
    var penWidths = [0.6, 1, 2.2]
    var highlighterWidths = [0.6, 1, 2.2]
    var eraserWidth = 1
    /// In points of the page.
    var eraserWidths = [17.0, 24, 60]
    var erasesStrokes = true
    /// Then whole strokes of the highlighter.
    var erasesHighlighterOnly = false
    var lassoIsRectangle = false
    var shape = ShapeKind.hexagon
    var stickyColor = 0xFAE16B
    static let stickyColors: [(name: String, color: Int)] = [
        ("노랑", 0xFAE16B), ("주황", 0xFFC58A), ("분홍", 0xFFA3A8), ("초록", 0x9BEB86), ("민트", 0x9FE8E0),
        ("하늘", 0xBFDFFF), ("보라", 0xDCCBFA), ("회색", 0xD9D9D6), ("하양", 0xFFFFFF)
    ]

    /// The chosen one of `pens`. Choosing one also makes it the current tool.
    var pen: PKInk.InkType {
        get { usesHighlighter ? .marker : PKInk.InkType(rawValue: penType) ?? .pen }
        set {
            if newValue != .marker { penType = newValue.rawValue }
            kind = newValue == .marker ? .highlighter : .pen
        }
    }

    /// The color of the pen on the paper of the note.
    var ink: Int {
        get { onDark ? darkPenColor : penColor }
        set { if onDark { darkPenColor = newValue } else { penColor = newValue } }
    }

    /// Color and width of the current tool. Only used for the pen and the highlighter.
    var color: Int {
        get { kind == .highlighter ? highlighterColor : ink }
        set { if kind == .highlighter { highlighterColor = newValue } else { ink = newValue } }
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
        get { kind == .highlighter ? highlighterColors : onDark ? darkPenColors : penColors }
        set { if kind == .highlighter { highlighterColors = newValue } else if onDark { darkPenColors = newValue } else { penColors = newValue } }
    }

    static func name(of color: Int) -> String {
        let names = [
            0xFFD60A: "노랑", 0x30D158: "초록", 0xFF6FAE: "분홍", 0x64D2FF: "하늘",
            0x000000: "검정", 0x0A5CFF: "파랑", 0xE5202B: "빨강", 0x1E8E3E: "초록",
            0xFFFFFF: "하양", 0x5AA9FF: "파랑", 0xFF6961: "빨강", 0x5FD38D: "초록"
        ]
        return names[color] ?? String(format: "내 색 %06X", color)
    }

    var tool: PKTool {
        switch kind {
        case .pen, .highlighter: inkingTool
        // As wide as its mark, however the Pencil is held. The canvas does not erase whole strokes, because it knows no width for that.
        case .eraser: erasesStrokes || erasesHighlighterOnly ? PKEraserTool(.vector) : PKEraserTool(.fixedWidthBitmap, width: points)
        // The canvas does not draw with these.
        case .read, .lasso, .shape, .structure, .text, .tape, .select, .sticky: PKLassoTool()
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
        var settings = try? JSONDecoder().decode(ToolSettings.self, from: merged)
        if settings?.kind == .highlighter { settings?.usesHighlighter = true }
        return settings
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
            .font(.toolIcon)
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

let toolBarHeight: CGFloat = 50

extension Font {
    /// The lines of `PenIcon` are as thick as those of a symbol in this size.
    static let toolIcon = Font.system(size: 19)
}

/// The side of the page where the options of the tools are.
enum OptionsSide: String {
    case top, bottom, leading, trailing

    var isVertical: Bool { self == .leading || self == .trailing }

    var alignment: Alignment {
        switch self {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        }
    }

    static func nearest(to place: CGPoint, in area: CGRect) -> OptionsSide {
        let distances: [(OptionsSide, CGFloat)] = [
            (.top, place.y - area.minY), (.bottom, area.maxY - place.y),
            (.leading, place.x - area.minX), (.trailing, area.maxX - place.x)
        ]
        return distances.min { $0.1 < $1.1 }?.0 ?? .top
    }
}

/// The tools, and over the page undo and the options of the current tool.
struct ToolBar<Leading: View, Trailing: View>: View {
    @Binding var settings: ToolSettings
    let ref: CanvasRef
    let isPDF: Bool
    /// Where the pages are on the screen.
    let area: CGRect
    @Binding var tapes: [Tape]?
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing
    @State private var showingOptions = false
    /// The shortcut whose color is being changed.
    @State private var changing: Int?
    @State private var showingColors = false
    @State private var asksToAdd = false
    @AppStorage("optionsSide") private var chosenSide = OptionsSide.top
    @State private var box = CGRect.zero
    /// The part of the options that scrolls.
    @State private var scrollBox = CGRect.zero
    /// Where the finger took the options, and where it is now.
    @State private var moving: (start: CGPoint, place: CGPoint)?
    /// A color on its way to a text or a shape.
    @State private var dragged: (color: Int, place: CGPoint)?
    /// Lets the glass slide to the next chosen tool.
    @Namespace private var glass

    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar
            ScrollView(.horizontal, showsIndicators: false) { bar }
        }
        .background(Color.glass)
        .overlay {
            GeometryReader { bar in
                let corner = bar.frame(in: .global).origin
                // Nothing to choose while reading.
                if settings.kind != .read, area.width > 0 {
                    Group {
                        undoButtons
                            .padding(.leading, 8)
                            .padding(.top, 5)
                            .frame(width: area.width, height: area.height, alignment: .topLeading)
                        if hasOptions { floatingOptions }
                    }
                    .offset(x: area.minX - corner.x, y: area.minY - corner.y)
                }
                if let moving, isFar {
                    icon(of: settings.kind)
                        .font(.toolIcon)
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(Color.night, in: RoundedRectangle(cornerRadius: 14))
                        .environment(\.colorScheme, .dark)
                        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                        .position(x: moving.place.x - corner.x, y: moving.place.y - corner.y)
                        .allowsHitTesting(false)
                }
                if let dragged {
                    Circle()
                        .fill(Color(hex: dragged.color))
                        .stroke(.white, lineWidth: 3)
                        .frame(width: 46, height: 46)
                        .shadow(radius: 4)
                        .position(x: dragged.place.x - corner.x, y: dragged.place.y - corner.y)
                        .allowsHitTesting(false)
                }
            }
        }
        .alert("바로가기에 추가할까요?", isPresented: $asksToAdd) {
            Button("추가") { settings.presets.append(settings.color) }
            Button("취소", role: .cancel) {}
        } message: {
            Text("고른 색을 색상 바로가기에서 한 번에 고를 수 있습니다.")
        }
    }

    private var undoButtons: some View {
        HStack(spacing: 0) {
            iconButton("실행 취소", "arrow.uturn.backward") { ref.view?.undoManager?.undo() }
            iconButton("다시 실행", "arrow.uturn.forward") { ref.view?.undoManager?.redo() }
        }
        .padding(.horizontal, 4)
        .frame(height: 46)
        .background(Color.night, in: RoundedRectangle(cornerRadius: 14))
    }

    private var hasOptions: Bool {
        switch settings.kind {
        case .read, .lasso, .structure, .text: false
        case .pen, .highlighter, .eraser, .shape, .tape, .select, .sticky: true
        }
    }

    /// The only explanation is a line of text.
    private var side: OptionsSide { settings.kind == .select ? .top : chosenSide }

    private var line: AnyLayout { side.isVertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4)) }

    /// The options of the tool, which lie over the page at the side where the user puts them.
    private var floatingOptions: some View {
        line {
            fixedChoices
            if isWriting || settings.kind == .shape || settings.kind == .sticky {
                let axis: Axis.Set = side.isVertical ? .vertical : .horizontal
                ViewThatFits(in: axis) {
                    line { scrollingChoices }
                    ScrollView(axis, showsIndicators: false) {
                        line { scrollingChoices }
                    }
                    // The choices of another tool start from their beginning.
                    .id(settings.kind)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { scrollBox = $0 }
            }
        }
        .padding(side.isVertical ? .vertical : .horizontal, 8)
        .frame(width: side.isVertical ? 46 : nil, height: side.isVertical ? nil : 46)
        .background(Color.night, in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
        .environment(\.colorScheme, .dark)
        .tint(.starlight)
        .shadow(color: .black.opacity(0.2), radius: 5, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("도구 막대")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { box = $0 }
        .gesture(
            FreeDrag { start, way in
                guard scrollBox.contains(start), settings.kind != .eraser, settings.kind != .tape, settings.kind != .select else { return true }
                // There a color is taken out, or the colors scroll along the options.
                return settings.kind == .sticky && (side.isVertical ? abs(way.x) > abs(way.y) : abs(way.y) > abs(way.x))
            } onMove: { place in
                moving = (moving?.start ?? place, place)
            } onEnd: { place in
                withAnimation(.smooth(duration: 0.3)) {
                    if isFar, let place { chosenSide = .nearest(to: place, in: area) }
                    moving = nil
                }
            }
        )
        // Follows the finger at first, and is then carried as the icon of the tool.
        .offset(isFar ? .zero : way)
        .opacity(isFar ? 0 : 1)
        .animation(.easeOut(duration: 0.15), value: isFar)
        .padding(.leading, side == .top ? 112 : 8)
        // In the middle, as long as there is room beside undo.
        .padding(.trailing, side == .top && area.width > 700 ? 112 : 8)
        .padding(.vertical, side.isVertical ? 56 : 5)
        .frame(width: area.width, height: area.height, alignment: side.alignment)
    }

    private var way: CGSize {
        moving.map { CGSize(width: $0.place.x - $0.start.x, height: $0.place.y - $0.start.y) } ?? .zero
    }

    private var isFar: Bool { hypot(way.width, way.height) > 50 }

    private var isWriting: Bool { settings.kind == .pen || settings.kind == .highlighter }

    private var bar: some View {
        HStack(spacing: 4) {
            HStack(spacing: 2) {
                leading
                toolButton(.read)
                if isPDF { toolButton(.select) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                button("펜", isOn: isWriting, group: "tool") { choosePen() } label: {
                    VStack(spacing: 2) {
                        PenIcon(type: settings.pen, color: inkColor)
                        // Shows what the pen writes in.
                        Capsule().fill(inkColor).stroke(.white.opacity(0.6), lineWidth: 0.5).frame(width: 18, height: 4)
                    }
                }
                ForEach([ToolSettings.Kind.eraser, .lasso, .text, .shape, .structure, .tape, .sticky], id: \.self) { toolButton($0) }
            }
            HStack(spacing: 2) { trailing }
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .buttonStyle(BarButtonStyle())
        .padding(.horizontal, 8)
        .frame(height: toolBarHeight)
        .animation(.smooth(duration: 0.25), value: settings.kind)
    }

    private var inkColor: Color {
        Color(hex: settings.usesHighlighter ? settings.highlighterColor : settings.ink)
    }

    private var penMenu: some View {
        button("펜 종류", isOn: false) { showingOptions = true } label: {
            HStack(spacing: side.isVertical ? 1 : 6) {
                PenIcon(type: settings.pen, color: inkColor)
                if !side.isVertical { Text(ToolSettings.pens.first { $0.type == settings.pen }?.name ?? "").font(.subheadline) }
                Image(systemName: "chevron.down").font(.caption2)
            }
            .padding(.horizontal, side.isVertical ? 0 : 8)
            .fixedSize()
        }
        .popover(isPresented: Binding(get: { showingOptions && isWriting }, set: { showingOptions = $0 })) {
            lightPopover { options }
        }
    }

    private func choosePen() {
        if isWriting { showingOptions = true } else { settings.pen = settings.pen }
    }

    /// Stay in place while the others scroll.
    @ViewBuilder private var fixedChoices: some View {
        switch settings.kind {
        case .read, .lasso, .structure, .text, .sticky:
            EmptyView()
        case .select:
            Text("읽기에서 선택되지 않는 스캔한 글자 위를 끄세요. 글자를 읽는 데 몇 초 걸립니다.").font(.footnote).foregroundStyle(.secondary)
        case .pen, .highlighter:
            penMenu
            widths
            separator
        case .shape:
            widths
            separator
        case .eraser:
            if side.isVertical {
                ForEach(0..<3, id: \.self) { way in
                    button(Self.eraserWays[way], isOn: eraserWay.wrappedValue == way, group: "eraser") { eraserWay.wrappedValue = way } label: {
                        word(Self.eraserWays[way])
                    }
                }
            } else {
                Picker("지우개 방식", selection: eraserWay) {
                    ForEach(0..<3, id: \.self) { Text(Self.eraserWays[$0]).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            separator
            widths
        case .tape:
            Button { hideTapes(true) } label: { word("모두 가리기") }.disabled(tapes?.contains { !$0.isHiding } != true)
            Button { hideTapes(false) } label: { word("모두 보기") }.disabled(tapes?.contains(where: \.isHiding) != true)
        }
    }

    private static var eraserWays: [String] { ["획 단위", "문지른 만큼", "형광펜만"] }

    private var eraserWay: Binding<Int> {
        Binding {
            settings.erasesHighlighterOnly ? 2 : settings.erasesStrokes ? 0 : 1
        } set: {
            settings.erasesHighlighterOnly = $0 == 2
            if $0 != 2 { settings.erasesStrokes = $0 == 0 }
        }
    }

    /// In two lines where the options are narrow.
    @ViewBuilder private func word(_ text: String) -> some View {
        if side.isVertical {
            Text(text.replacing(" ", with: "\n")).font(.caption2).multilineTextAlignment(.center).frame(width: 44, height: 44)
        } else {
            Text(text).padding(.horizontal, 8).frame(height: 44)
        }
    }

    @ViewBuilder private var scrollingChoices: some View {
        if settings.kind == .sticky {
            ForEach(ToolSettings.stickyColors, id: \.color) { name, color in
                let isOn = settings.stickyColor == color
                Button { settings.stickyColor = color } label: {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color(hex: color))
                        .frame(width: 24, height: 24)
                        .padding(5)
                        .background(isOn ? Color.white.opacity(0.3) : .clear, in: RoundedRectangle(cornerRadius: 10))
                        .frame(width: side.isVertical ? 44 : 40, height: side.isVertical ? 40 : 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("포스트잇 \(name)")
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        } else {
            colors
        }
    }

    private func hideTapes(_ isHiding: Bool) {
        tapes = tapes?.map { Tape(id: $0.id, frame: $0.frame, isHiding: isHiding) }
    }

    private var separator: some View {
        Rectangle()
            .fill(.white.opacity(0.2))
            .frame(width: side.isVertical ? 24 : 1, height: side.isVertical ? 1 : 24)
            .padding(side.isVertical ? .vertical : .horizontal, 6)
    }

    @ViewBuilder private func icon(of kind: ToolSettings.Kind) -> some View {
        switch kind {
        case .pen, .highlighter: PenIcon(type: settings.pen, color: inkColor)
        case .tape: TapeIcon()
        default: Image(systemName: kind == .lasso && settings.lassoIsRectangle ? "rectangle.dashed" : kind.icon)
        }
    }

    private func toolButton(_ kind: ToolSettings.Kind) -> some View {
        let isOn = settings.kind == kind
        return button(kind.name, isOn: isOn, group: "tool") {
            if isOn, kind.hasOptions { showingOptions = true } else { settings.kind = kind }
        } label: {
            icon(of: kind)
        }
        .accessibilityHint(isOn && kind.hasOptions ? "한 번 더 누르면 종류를 고릅니다" : "")
        .popover(isPresented: Binding(get: { showingOptions && isOn }, set: { showingOptions = $0 })) {
            lightPopover {
                switch kind {
                case .lasso: lassoOptions
                case .shape: shapeOptions
                default: options
                }
            }
        }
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
                        .stroke(Color(hex: settings.ink == 0xFFFFFF ? 0 : settings.ink), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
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

    /// Kind of pen and width, shown when the chosen pen is tapped again.
    private var options: some View {
        VStack(spacing: 16) {
            if isWriting {
                HStack(spacing: 6) {
                    ForEach(ToolSettings.pens, id: \.type.rawValue) { pen in
                        let isOn = settings.pen == pen.type
                        Button { settings.pen = pen.type } label: {
                            VStack(spacing: 6) {
                                PenIcon(type: pen.type, color: Color(hex: pen.type == .marker ? settings.highlighterColor : settings.ink))
                                Text(pen.name).font(.footnote)
                            }
                            .frame(width: 60, height: 64)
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
                .stroke(Color(.systemGray3), lineWidth: settings.color == 0xFFFFFF ? 1 : 0)
                .frame(height: settings.points)
                .frame(height: settings.widthRange.upperBound)
            Slider(value: $settings.points, in: settings.widthRange) { Text("두께") }
        }
        .padding(20)
        .frame(width: 364)
    }

    @ViewBuilder private var colors: some View {
        ForEach(Array(settings.presets.enumerated()), id: \.offset) { index, color in
            let isOn = settings.color == color
            Button { if isOn { changing = index } else { settings.color = color } } label: {
                swatch(isOn: isOn) {
                    Circle()
                        .fill(Color(hex: color))
                        .stroke(.white.opacity(0.35), lineWidth: 1)
                        .overlay {
                            if isOn {
                                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(color == 0xFFFFFF ? .black : .white).shadow(radius: 1)
                            }
                        }
                }
            }
            .buttonStyle(.plain)
            .gesture(paint(with: color))
            .accessibilityLabel(ToolSettings.name(of: color))
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .accessibilityHint(isOn ? "한 번 더 누르면 바로가기의 색을 바꾸거나 지웁니다" : "")
            .popover(isPresented: Binding(get: { changing == index }, set: { if !$0 { changing = nil } })) {
                lightPopover {
                    VStack(spacing: 0) {
                        ColorPane(color: color) { new in
                            guard settings.presets.indices.contains(index) else { return }
                            settings.presets[index] = new
                            settings.color = new
                        } onDone: { changing = nil }
                        Divider()
                        Button("바로가기에서 삭제", systemImage: "trash", role: .destructive) {
                            changing = nil
                            settings.presets.remove(at: index)
                        }
                        .disabled(settings.presets.count == 1)
                        .padding(16)
                    }
                    .frame(width: 375, height: 600)
                }
            }
        }
        let isOwn = !settings.presets.contains(settings.color)
        Button { showingColors = true } label: {
            swatch(isOn: isOwn) {
                Circle()
                    .fill(isOwn ? Color(hex: settings.color) : .clear)
                    .strokeBorder(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center), lineWidth: 4)
                    .overlay { if !isOwn { Image(systemName: "plus").font(.system(size: 9, weight: .bold)) } }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("다른 색")
        .accessibilityAddTraits(isOwn ? .isSelected : [])
        .popover(isPresented: $showingColors) {
            lightPopover {
                ColorPane(color: settings.color) { settings.color = $0 } onDone: { showingColors = false }
                    .frame(width: 375, height: 550)
                    // Asks once the popover is gone, which would hide the question.
                    .onDisappear { if !settings.presets.contains(settings.color) { asksToAdd = true } }
            }
        }
    }

    private func swatch(isOn: Bool, @ViewBuilder _ circle: () -> some View) -> some View {
        circle()
            .frame(width: 24, height: 24)
            .padding(5)
            .background(isOn ? Color.white.opacity(0.3) : .clear, in: Circle())
            .frame(width: side.isVertical ? 44 : 40, height: side.isVertical ? 40 : 44)
            .contentShape(Rectangle())
    }

    /// Dragged out of the options, a color can be dropped on a text or a shape. Along them the colors scroll.
    private func paint(with color: Int) -> some UIGestureRecognizerRepresentable {
        FreeDrag { _, _ in true } onMove: { place in
            if dragged != nil || !box.contains(place) { dragged = (color, place) }
        } onEnd: { place in
            dragged = nil
            if let place, !box.contains(place) { ref.canvas?.paint(color, at: place) }
        }
    }

    private var widths: some View {
        ForEach(ToolSettings.widthNames.indices, id: \.self) { index in
            let isOn = settings.width == index
            button(ToolSettings.widthNames[index], isOn: isOn, group: "width") {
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
        button(name, isOn: false, action: action) { Image(systemName: icon) }
    }

    /// The chosen one of a group lies under glass.
    private func button(
        _ name: String, isOn: Bool, group: String = "", action: @escaping () -> Void, @ViewBuilder label: () -> some View
    ) -> some View {
        Button(action: action) {
            label()
                .font(.toolIcon)
                .foregroundStyle(.white)
                .frame(minWidth: 44, minHeight: 40)
                .background {
                    if isOn {
                        Color.clear
                            .glassEffect(.regular.tint(.white.opacity(0.2)), in: Capsule())
                            .matchedGeometryEffect(id: group, in: glass)
                    }
                }
                .environment(\.colorScheme, .dark)
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A drag beside the scrolling of the colors, which a drag of SwiftUI would stop.
private struct FreeDrag: UIGestureRecognizerRepresentable {
    /// Whether a drag from a place of the window in this direction counts.
    let begins: (CGPoint, CGPoint) -> Bool
    let onMove: (CGPoint) -> Void
    /// Without a place when the drag was interrupted.
    let onEnd: (CGPoint?) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let place = pan.location(in: nil)
        switch pan.state {
        case .began, .changed: onMove(place)
        case .ended: onEnd(place)
        default: onEnd(nil)
        }
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { context.coordinator.begins = begins }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(begins: begins) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var begins: (CGPoint, CGPoint) -> Bool

        init(begins: @escaping (CGPoint, CGPoint) -> Bool) { self.begins = begins }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let (place, way) = (pan.location(in: nil), pan.translation(in: nil))
            return begins(CGPoint(x: place.x - way.x, y: place.y - way.y), way)
        }

        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { other is UIPanGestureRecognizer }
    }
}

/// The system's colors.
struct ColorPane: UIViewControllerRepresentable {
    let color: Int
    let onPick: (Int) -> Void
    let onDone: () -> Void

    func makeUIViewController(context: Context) -> UIColorPickerViewController {
        let controller = UIColorPickerViewController()
        controller.supportsAlpha = false
        controller.selectedColor = UIColor(Color(hex: color))
        controller.overrideUserInterfaceStyle = .light
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIColorPickerViewController, context: Context) { context.coordinator.parent = self }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: NSObject, UIColorPickerViewControllerDelegate {
        var parent: ColorPane

        init(parent: ColorPane) { self.parent = parent }

        func colorPickerViewController(_ controller: UIColorPickerViewController, didSelect color: UIColor, continuously: Bool) {
            parent.onPick(Color(color).hex)
        }

        func colorPickerViewControllerDidFinish(_ controller: UIColorPickerViewController) { parent.onDone() }
    }
}

/// A strip of tape with torn ends over two lines of writing, in the lines of the symbols beside it.
struct TapeIcon: View {
    var body: some View {
        Canvas { context, _ in
            let style = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
            var writing = Path()
            for (y, from, to) in [(4.5, 3.0, 17.0), (19.5, 7.0, 21.0)] {
                writing.move(to: CGPoint(x: from, y: y))
                writing.addLine(to: CGPoint(x: to, y: y))
            }
            context.stroke(writing, with: .color(.primary), style: style)
            var strip = context
            strip.translateBy(x: 12, y: 12)
            strip.rotate(by: .degrees(-14))
            let corners: [(Double, Double)] = [
                (-10.5, -4), (10.5, -4), (9, -2), (10.5, 0), (9, 2), (10.5, 4),
                (-10.5, 4), (-9, 2), (-10.5, 0), (-9, -2)
            ]
            let tape = Path {
                $0.addLines(corners.map { CGPoint(x: $0.0, y: $0.1) })
                $0.closeSubpath()
            }
            strip.fill(tape, with: .color(Color(uiColor: Tape.color)))
            strip.stroke(tape, with: .color(.primary), style: style)
        }
        .frame(width: 24, height: 24)
    }
}

/// A pen drawn in lines like the symbols beside it. Only its tip has the color it writes in.
struct PenIcon: View {
    let type: PKInk.InkType
    let color: Color

    var body: some View {
        Canvas { context, _ in
            var canvas = context
            // Drawn with the tip up, and turned like the pens of the system's symbols.
            canvas.translateBy(x: 12, y: 12)
            canvas.rotate(by: .degrees(225))
            canvas.translateBy(x: -12, y: -12)
            func draw(_ points: (Double, Double)..., fill: Color = .clear) {
                let path = Path {
                    $0.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
                    $0.closeSubpath()
                }
                canvas.fill(path, with: .color(fill))
                canvas.stroke(path, with: .color(.primary), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            let edge = type == .marker ? 7.0 : 8.5
            draw((edge, 10), (24 - edge, 10), (24 - edge, 23), (edge, 23))
            switch type {
            case .marker:
                draw((7, 10), (9, 6), (15, 6), (17, 10))
                draw((9, 6), (9, 3.5), (15, 0.5), (15, 6), fill: color)
            case .monoline:
                draw((8.5, 10), (10.7, 5), (13.3, 5), (15.5, 10))
                draw((10.7, 5), (10.7, 1), (13.3, 1), (13.3, 5), fill: color)
            case .fountainPen:
                draw((9.5, 10), (7.5, 6), (12, 0), (16.5, 6), (14.5, 10), fill: color)
                draw((12, 2), (12, 6))
            case .pencil:
                draw((8.5, 10), (12, 1), (15.5, 10))
                draw((10.3, 5.4), (12, 1), (13.7, 5.4), fill: color)
            default:
                draw((8.5, 10), (10.2, 2), (13.8, 2), (15.5, 10), fill: color)
            }
        }
        .frame(width: 24, height: 24)
    }
}
