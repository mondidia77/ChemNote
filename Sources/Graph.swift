import SwiftUI

/// Reads a function of x as it is written by hand or typed, such as `y = x² − 2x` or `2sin 3x`. Nil when it is none.
func readFunction(_ text: String) -> ((Double) -> Double)? {
    var reader = FunctionReader(text)
    return reader.read()
}

private struct FunctionReader {
    private enum Token: Equatable {
        case number(Double), name(String), sign(Character)
    }

    private typealias Function = (Double) -> Double

    private static func function(named name: String) -> Function? {
        switch name {
        case "arcsin", "asin": return { asin($0) }
        case "arccos", "acos": return { acos($0) }
        case "arctan", "atan": return { atan($0) }
        case "sinh": return { sinh($0) }
        case "cosh": return { cosh($0) }
        case "tanh": return { tanh($0) }
        case "sin": return { sin($0) }
        case "cos": return { cos($0) }
        case "tan": return { tan($0) }
        case "sec": return { 1 / cos($0) }
        case "csc": return { 1 / sin($0) }
        case "cot": return { 1 / tan($0) }
        case "sqrt": return { $0.squareRoot() }
        case "abs": return { abs($0) }
        case "exp": return { exp($0) }
        case "ln": return { log($0) }
        case "log": return { log10($0) }
        default: return nil
        }
    }

    /// The longer ones first, or sinh would be sin.
    private static let names = [
        "arcsin", "arccos", "arctan", "asin", "acos", "atan", "sinh", "cosh", "tanh", "sqrt",
        "sin", "cos", "tan", "sec", "csc", "cot", "abs", "exp", "log", "ln", "pi", "e", "x"
    ]
    private static let raised: [Character: Character] = [
        "⁰": "0", "¹": "1", "²": "2", "³": "3", "⁴": "4", "⁵": "5", "⁶": "6", "⁷": "7", "⁸": "8", "⁹": "9",
        "⁺": "+", "⁻": "-", "⁽": "(", "⁾": ")", "ˣ": "x"
    ]
    private static let same: [Character: Character] = [
        "−": "-", "–": "-", "—": "-", "×": "*", "·": "*", "∙": "*", "⋅": "*", "÷": "/", "∕": "/",
        "[": "(", "]": ")", "{": "(", "}": ")"
    ]

    private var tokens: [Token] = []
    private var index = 0
    private var isReadable = true
    /// Inside |…| the next line ends it instead of starting another.
    private var isInsideBars = false

    init(_ text: String) {
        var line = ""
        var isRaised = false
        for character in text.lowercased() {
            let low = Self.raised[character]
            if low != nil, !isRaised { line += "^(" }
            if low == nil, isRaised { line += ")" }
            isRaised = low != nil
            line.append(low ?? Self.same[character] ?? character)
        }
        if isRaised { line += ")" }
        // Only the side with x, after y = or f(x) =.
        let sides = line.components(separatedBy: "=")
        let name = sides[0].filter { !$0.isWhitespace }
        guard sides.count == 1 || sides.count == 2 && (name == "y" || name.count == 4 && name.hasSuffix("(x)")) else {
            isReadable = false
            return
        }
        scan(Array(sides[sides.count - 1]))
    }

    private mutating func scan(_ letters: [Character]) {
        var place = 0
        while place < letters.count, isReadable {
            let letter = letters[place]
            if letter.isWhitespace {
                place += 1
            } else if letter.isASCII, letter.isNumber || letter == "." {
                let digits = letters[place...].prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
                place += digits.count
                if let number = Double(String(digits)) { tokens.append(.number(number)) } else { isReadable = false }
            } else if letter == "π" {
                tokens.append(.number(.pi))
                place += 1
            } else if letter == "√" {
                tokens.append(.name("sqrt"))
                place += 1
            } else if letter.isLetter {
                let rest = String(letters[place...])
                guard let name = Self.names.first(where: { rest.hasPrefix($0) }) else {
                    isReadable = false
                    return
                }
                place += name.count
                tokens.append(name == "pi" ? .number(.pi) : name == "e" ? .number(M_E) : .name(name))
            } else if "+-*/^()|".contains(letter) {
                tokens.append(.sign(letter))
                place += 1
            } else {
                isReadable = false
            }
        }
    }

    mutating func read() -> ((Double) -> Double)? {
        guard isReadable, !tokens.isEmpty, let result = sum(), index == tokens.count else { return nil }
        return result
    }

    private var next: Token? { index < tokens.count ? tokens[index] : nil }

    private mutating func take(_ sign: Character) -> Bool {
        guard next == .sign(sign) else { return false }
        index += 1
        return true
    }

    private mutating func sum() -> Function? {
        guard var left = product() else { return nil }
        while true {
            let old = left
            if take("+") {
                guard let right = product() else { return nil }
                left = { old($0) + right($0) }
            } else if take("-") {
                guard let right = product() else { return nil }
                left = { old($0) - right($0) }
            } else {
                return left
            }
        }
    }

    private mutating func product() -> Function? {
        guard var left = signed() else { return nil }
        while true {
            let old = left
            if take("*") {
                guard let right = signed() else { return nil }
                left = { old($0) * right($0) }
            } else if take("/") {
                guard let right = signed() else { return nil }
                left = { old($0) / right($0) }
            } else if startsFactor {
                guard let right = power() else { return nil }
                left = { old($0) * right($0) }
            } else {
                return left
            }
        }
    }

    /// Whether what follows is multiplied without a sign, like the x in 2x.
    private var startsFactor: Bool {
        switch next {
        case .number, .name: true
        case .sign(let sign): sign == "(" || sign == "|" && !isInsideBars
        case nil: false
        }
    }

    private mutating func signed() -> Function? {
        if take("-") {
            guard let value = signed() else { return nil }
            return { -value($0) }
        }
        _ = take("+")
        return power()
    }

    private mutating func power() -> Function? {
        guard let base = factor() else { return nil }
        guard take("^") else { return base }
        guard let exponent = exponent() else { return nil }
        return { pow(base($0), exponent($0)) }
    }

    private mutating func exponent() -> Function? {
        if take("-") {
            guard let value = power() else { return nil }
            return { -value($0) }
        }
        return power()
    }

    private mutating func factor() -> Function? {
        guard let token = next else { return nil }
        index += 1
        switch token {
        case .number(let number):
            return { _ in number }
        case .name(let name):
            if name == "x" { return { $0 } }
            guard let function = Self.function(named: name) else { return nil }
            // sin²x is the square of sin x.
            var raise: Function?
            if take("^") {
                raise = exponent()
                if raise == nil { return nil }
            }
            guard let inner = next == .sign("(") ? factor() : argument() else { return nil }
            guard let raise else { return { function(inner($0)) } }
            return { pow(function(inner($0)), raise($0)) }
        case .sign(let sign):
            guard sign == "(" || sign == "|" && !isInsideBars else { return nil }
            let wasInside = isInsideBars
            isInsideBars = sign == "|"
            defer { isInsideBars = wasInside }
            guard let value = sum(), take(sign == "|" ? "|" : ")") else { return nil }
            return sign == "|" ? { abs(value($0)) } : value
        }
    }

    /// Without brackets a function takes all that is multiplied, as in sin 2x, up to the next function.
    private mutating func argument() -> Function? {
        if take("-") {
            guard let value = argument() else { return nil }
            return { -value($0) }
        }
        guard var left = power() else { return nil }
        while startsFactor {
            if case .name(let name) = next, name != "x" { break }
            let old = left
            guard let right = power() else { return nil }
            left = { old($0) * right($0) }
        }
        return left
    }
}

extension Graph {
    static let colors: [UIColor] = [
        UIColor(red: 0.04, green: 0.36, blue: 1, alpha: 1), UIColor(red: 0.9, green: 0.13, blue: 0.17, alpha: 1),
        UIColor(red: 0.12, green: 0.56, blue: 0.24, alpha: 1), UIColor(red: 0.6, green: 0.3, blue: 0.8, alpha: 1)
    ]

    var lines: [String] {
        formulas.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The lines that are no function of x.
    var unread: [String] { lines.filter { readFunction($0) == nil } }

    var hasArea: Bool { minX < maxX && minY < maxY && [minX, maxX, minY, maxY].allSatisfy { $0.isFinite && abs($0) < 1e9 } }

    /// 1, 2 or 5 times a power of ten, so that there are about six steps.
    static func step(for length: Double) -> Double {
        let rough = length / 6
        let unit = pow(10, floor(log10(rough)))
        return unit * ([1.0, 2, 5].first { $0 * unit >= rough } ?? 10)
    }

    /// Draws into the current context.
    func draw(in area: CGRect) {
        guard hasArea, area.width > 0, area.height > 0, let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        defer { context.restoreGState() }
        UIColor.white.setFill()
        context.fill(area)
        context.clip(to: area)
        let wide = Double(area.width) / (maxX - minX)
        let high = Double(area.height) / (maxY - minY)
        func x(_ value: Double) -> CGFloat { area.minX + CGFloat((value - minX) * wide) }
        func y(_ value: Double) -> CGFloat { area.maxY - CGFloat((value - minY) * high) }
        func line(_ from: CGPoint, _ to: CGPoint) {
            context.move(to: from)
            context.addLine(to: to)
            context.strokePath()
        }

        let stepX = Self.step(for: maxX - minX)
        let stepY = Self.step(for: maxY - minY)
        let columns = Array(stride(from: (minX / stepX).rounded(.up) * stepX, through: maxX, by: stepX))
        let rows = Array(stride(from: (minY / stepY).rounded(.up) * stepY, through: maxY, by: stepY))
        context.setLineWidth(0.7)
        context.setStrokeColor(UIColor(white: 0.86, alpha: 1).cgColor)
        for value in columns { line(CGPoint(x: x(value), y: area.minY), CGPoint(x: x(value), y: area.maxY)) }
        for value in rows { line(CGPoint(x: area.minX, y: y(value)), CGPoint(x: area.maxX, y: y(value))) }

        // At the edge when 0 is not in sight.
        let axis = CGPoint(x: x(min(max(0, minX), maxX)), y: y(min(max(0, minY), maxY)))
        context.setLineWidth(1.4)
        context.setStrokeColor(UIColor.darkGray.cgColor)
        line(CGPoint(x: area.minX, y: axis.y), CGPoint(x: area.maxX, y: axis.y))
        line(CGPoint(x: axis.x, y: area.minY), CGPoint(x: axis.x, y: area.maxY))

        let size = min(max(area.width / 28, 8), 15)
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size), .foregroundColor: UIColor.darkGray]
        func write(_ value: Double, at point: CGPoint) {
            let text = String(format: "%g", (value * 1e9).rounded() / 1e9) as NSString
            let box = text.size(withAttributes: attributes)
            // Numbers at an edge stay inside.
            let corner = CGPoint(
                x: min(max(point.x, area.minX + 2), area.maxX - box.width - 2),
                y: min(max(point.y, area.minY + 2), area.maxY - box.height - 2))
            text.draw(at: corner, withAttributes: attributes)
        }
        for value in columns where abs(value) > stepX / 2 { write(value, at: CGPoint(x: x(value) - size / 3, y: axis.y + 2)) }
        for value in rows where abs(value) > stepY / 2 { write(value, at: CGPoint(x: axis.x + 4, y: y(value) - size * 0.6)) }

        context.setLineWidth(max(area.width / 160, 1.8))
        context.setLineJoin(.round)
        let height = maxY - minY
        for (index, function) in lines.compactMap({ readFunction($0) }).enumerated() {
            context.setStrokeColor(Self.colors[index % Self.colors.count].cgColor)
            var last: Double?
            for place in stride(from: 0, through: Double(area.width), by: 0.5) {
                let result = function(minX + place / wide)
                guard !result.isNaN else {
                    last = nil
                    continue
                }
                // Far outside is as good as the edge, and too large numbers cannot be drawn.
                let value = min(max(result, minY - height), maxY + height)
                let point = CGPoint(x: area.minX + CGFloat(place), y: y(value))
                // From one end to the other at once is a gap, like that of tan x.
                if let last, abs(value - last) < height { context.addLine(to: point) } else { context.move(to: point) }
                last = value
            }
            context.strokePath()
        }
    }
}

struct GraphDraft: Identifiable {
    /// That of the card when it is on the page already.
    var id = UUID()
    var graph = Graph(formulas: "")
    /// Only of what was just read, like `area`.
    var handwriting: Data?
    var area: CGRect?
    var isPlaced = false
}

/// Shows what was read beside the graph, to correct it before it is put on the page.
struct GraphView: View {
    let draft: GraphDraft
    let onDone: (Graph) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var graph: Graph
    @FocusState private var isTyping: Bool

    init(draft: GraphDraft, onDone: @escaping (Graph) -> Void) {
        self.draft = draft
        self.onDone = onDone
        _graph = State(initialValue: draft.graph)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let image = draft.handwriting.flatMap({ UIImage(data: $0) }) {
                    Section("내 필기") {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 120)
                            .accessibilityLabel("내 필기")
                    }
                }
                Section {
                    TextField("예: y = x² − 2x", text: $graph.formulas, axis: .vertical)
                        .font(.title3)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($isTyping)
                        .accessibilityIdentifier("함수식")
                    ForEach(graph.unread, id: \.self) { line in
                        Label("\(line): 읽을 수 없는 식입니다.", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("함수식")
                } footer: {
                    Text("x의 함수를 한 줄에 하나씩 씁니다. x^2, sin 2x, √x, e^(-x), ln x, |x|처럼 쓸 수 있습니다.")
                }
                Section("그래프") {
                    picture.frame(maxWidth: .infinity)
                    range("x", $graph.minX, $graph.maxX)
                    range("y", $graph.minY, $graph.maxY)
                }
            }
            .navigationTitle(draft.isPlaced ? "그래프 편집" : "그래프 그리기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(draft.isPlaced ? "완료" : "넣기") {
                        onDone(graph)
                        dismiss()
                    }
                    .disabled(!isReady)
                }
            }
            .onAppear { isTyping = graph.formulas.isEmpty }
        }
    }

    private var isReady: Bool { !graph.lines.isEmpty && graph.unread.isEmpty && graph.hasArea }

    private var picture: some View {
        let graph = graph
        return Canvas { context, size in
            context.withCGContext { page in
                UIGraphicsPushContext(page)
                graph.draw(in: CGRect(origin: .zero, size: size))
                UIGraphicsPopContext()
            }
        }
        .frame(width: 320, height: 320)
        .border(Color(.systemGray4))
        .accessibilityLabel("그래프 미리보기")
    }

    private func range(_ name: String, _ from: Binding<Double>, _ to: Binding<Double>) -> some View {
        HStack {
            Text("\(name) 범위")
            Spacer()
            TextField("최소", value: from, format: .number).accessibilityLabel("\(name) 최소")
            Text("~")
            TextField("최대", value: to, format: .number).accessibilityLabel("\(name) 최대")
        }
        .multilineTextAlignment(.center)
        .textFieldStyle(.roundedBorder)
        .keyboardType(.numbersAndPunctuation)
    }
}
