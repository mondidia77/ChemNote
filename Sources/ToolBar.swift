import SwiftUI
import PencilKit

/// The chosen writing tool. Kept for the next note and the next launch.
struct ToolSettings: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case pen, highlighter, eraser, lasso

        var name: String {
            switch self {
            case .pen: "펜"
            case .highlighter: "형광펜"
            case .eraser: "지우개"
            case .lasso: "올가미"
            }
        }

        var icon: String {
            switch self {
            case .pen: "pencil.tip"
            case .highlighter: "highlighter"
            case .eraser: "eraser"
            case .lasso: "lasso"
            }
        }
    }

    static let pens: [(name: String, type: PKInk.InkType)] = [
        ("펜", .pen), ("볼펜", .monoline), ("만년필", .fountainPen), ("연필", .pencil)
    ]
    static let widthNames = ["가늘게", "보통", "굵게"]

    var kind = Kind.pen
    var penType = PKInk.InkType.pen.rawValue
    var penColor = 0x000000
    var penWidth = 1
    var highlighterColor = 0xFFD60A
    var highlighterWidth = 1
    var erasesStrokes = true

    /// Color and width of the current tool. Only used for the pen and the highlighter.
    var color: Int {
        get { kind == .highlighter ? highlighterColor : penColor }
        set { if kind == .highlighter { highlighterColor = newValue } else { penColor = newValue } }
    }
    var width: Int {
        get { kind == .highlighter ? highlighterWidth : penWidth }
        set { if kind == .highlighter { highlighterWidth = newValue } else { penWidth = newValue } }
    }
    var presets: [(name: String, color: Int)] {
        kind == .highlighter
            ? [("노랑", 0xFFD60A), ("초록", 0x30D158), ("분홍", 0xFF6FAE), ("하늘", 0x64D2FF)]
            : [("검정", 0x000000), ("파랑", 0x0A5CFF), ("빨강", 0xE5202B), ("초록", 0x1E8E3E)]
    }

    var tool: PKTool {
        switch kind {
        case .pen: inkingTool(PKInk.InkType(rawValue: penType) ?? .pen)
        case .highlighter: inkingTool(.marker)
        case .eraser: erasesStrokes ? PKEraserTool(.vector) : PKEraserTool(.bitmap, width: 24)
        case .lasso: PKLassoTool()
        }
    }

    private func inkingTool(_ type: PKInk.InkType) -> PKInkingTool {
        let range = type.validWidthRange
        let width = min(max(type.defaultWidth * [0.6, 1, 2.2][width], range.lowerBound), range.upperBound)
        // The ink lies above an imported PDF, whose text must stay readable under the highlighter.
        let opacity = type == .marker ? 0.4 : 1
        return PKInkingTool(type, color: UIColor(Color(hex: color)).withAlphaComponent(opacity), width: width)
    }

    static func load() -> ToolSettings {
        UserDefaults.standard.data(forKey: "tools")
            .flatMap { try? JSONDecoder().decode(ToolSettings.self, from: $0) } ?? ToolSettings()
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

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                iconButton("실행 취소", "arrow.uturn.backward") { ref.view?.undoManager?.undo() }
                iconButton("다시 실행", "arrow.uturn.forward") { ref.view?.undoManager?.redo() }
                separator
                ForEach(ToolSettings.Kind.allCases, id: \.self) { kind in
                    iconButton(kind.name, kind.icon, isOn: settings.kind == kind) { settings.kind = kind }
                }
                if settings.kind != .lasso { separator }
                switch settings.kind {
                case .pen:
                    penMenu
                    colors
                    separator
                    widths
                case .highlighter:
                    colors
                    separator
                    widths
                case .eraser:
                    Picker("지우개 방식", selection: $settings.erasesStrokes) {
                        Text("획 단위").tag(true)
                        Text("문지른 만큼").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                case .lasso:
                    EmptyView()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var separator: some View {
        Divider().frame(height: 24).padding(.horizontal, 6)
    }

    private var penMenu: some View {
        Menu {
            Picker("펜 종류", selection: $settings.penType) {
                ForEach(ToolSettings.pens, id: \.type.rawValue) { Text($0.name).tag($0.type.rawValue) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(ToolSettings.pens.first { $0.type.rawValue == settings.penType }?.name ?? "펜")
                Image(systemName: "chevron.down").imageScale(.small)
            }
            .frame(minWidth: 64, minHeight: 44)
        }
        .accessibilityLabel("펜 종류")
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
            Button { settings.width = index } label: {
                Capsule()
                    .fill(.primary)
                    .frame(width: 22, height: [2, 4, 8][index])
                    .frame(width: 40, height: 36)
                    .background(isOn ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .frame(height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ToolSettings.widthNames[index])
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }

    private func iconButton(
        _ name: String, _ icon: String, isOn: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(isOn ? Color.accentColor : .primary)
                .frame(width: 44, height: 36)
                .background(isOn ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
