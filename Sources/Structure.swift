import JavaScriptCore
import SwiftUI

/// The chemistry library, which runs on the device. It knows how to lay out a molecule and how many bonds atoms can have.
@MainActor
enum Chemistry {
    private static let context: JSContext? = {
        let context = JSContext()
        for name in ["openchemlib", "structure"] {
            guard let file = Bundle.main.url(forResource: name, withExtension: "js"),
                  let script = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            context?.evaluateScript(script)
        }
        return context
    }()

    /// Nil when the text is not a molecule.
    static func read(_ smiles: String) -> Structure? { call("readSmiles", [smiles]) }

    /// Nil when nothing was read or a bond has no atom.
    static func read(_ reading: StructureReading) -> Structure? {
        guard let json = try? JSONEncoder().encode(reading) else { return nil }
        return call("readDrawing", [String(decoding: json, as: UTF8.self)])
    }

    /// The chain or ring that one line makes on an empty sheet.
    static func read(_ line: [CGPoint]) -> Structure? {
        guard let first = line.first, let last = line.last else { return nil }
        let shape = cleanShape(line)
        var corners = shape?.points ?? [first, last]
        // A ring of six drawn quickly looks like a circle.
        if shape?.hasCorners == false {
            let box = bounds(of: corners)
            corners = (0...6).map { step in
                let angle = CGFloat(step % 6) * .pi / 3 - .pi / 2
                return CGPoint(x: box.midX + box.width / 2 * cos(angle), y: box.midY + box.height / 2 * sin(angle))
            }
        }
        let isRing = corners.count > 3 && corners[0] == corners[corners.count - 1]
        if isRing { corners.removeLast() }
        let atoms = corners.enumerated().map { StructureReading.Atom(id: $0, element: "C", charge: 0, x: $1.x, y: $1.y) }
        let bonds = (1..<corners.count + (isRing ? 1 : 0)).map {
            StructureReading.Bond(from: $0 - 1, to: $0 % corners.count, order: 1, wedge: 0)
        }
        return read(StructureReading(atoms: atoms, bonds: bonds, uncertain: []))
    }

    /// Nil when nothing would be left.
    static func change(_ structure: Structure, _ name: String, _ index: Int, _ value: Any = 0) -> Structure? {
        call("change", [structure.molfile, name, index, value, structure.bonds.map(\.side)])
    }

    /// The atoms of every ring, in their order around it.
    static func rings(of structure: Structure) -> [[Int]] {
        let answer = context?.objectForKeyedSubscript("rings")?.call(withArguments: [structure.molfile])
        return (try? JSONDecoder().decode([[Int]].self, from: Data((answer?.toString() ?? "").utf8))) ?? []
    }

    /// Errors of the script become nil too.
    private static func call(_ name: String, _ arguments: [Any]) -> Structure? {
        guard let answer = context?.objectForKeyedSubscript(name)?.call(withArguments: arguments), answer.isString,
              let json = answer.toString() else { return nil }
        return try? JSONDecoder().decode(Structure.self, from: Data(json.utf8))
    }
}

extension Structure {
    var warnings: [String] {
        atoms.filter(\.hasTooManyBonds).map { "\($0.label) 원자의 결합이 \($0.bonds)개로 너무 많습니다." }
    }

    /// Carbon is only a corner, unless something about it has to be seen. At an end it is written, such as CH₃.
    private func isWritten(_ index: Int) -> Bool {
        atoms[index].label != "C" || atoms[index].charge != 0 || bonds.filter { $0.from == index || $0.to == index }.count < 2
    }

    /// Draws into the current context.
    func draw(in frame: CGRect, fontSize: CGFloat, ink: UIColor = .black, marksErrors: Bool = false) {
        let points = self.points(fontSize: fontSize).map { CGPoint(x: $0.x + frame.minX, y: $0.y + frame.minY) }
        for bond in bonds { draw(bond, points, fontSize, ink) }
        for index in atoms.indices {
            let color: UIColor = marksErrors && atoms[index].hasTooManyBonds ? .systemRed : ink
            if isWritten(index) {
                write(index, points, fontSize, color)
            } else if color != ink {
                color.setFill()
                UIBezierPath(arcCenter: points[index], radius: fontSize / 4, startAngle: 0, endAngle: 2 * .pi, clockwise: true).fill()
            }
        }
    }

    private func draw(_ bond: Bond, _ points: [CGPoint], _ fontSize: CGFloat, _ ink: UIColor) {
        var (start, end) = (points[bond.from], points[bond.to])
        let length = max(hypot(end.x - start.x, end.y - start.y), 0.01)
        let along = CGPoint(x: (end.x - start.x) / length, y: (end.y - start.y) / length)
        let across = CGPoint(x: -along.y, y: along.x)
        func move(_ point: CGPoint, _ far: CGFloat, _ aside: CGFloat) -> CGPoint {
            CGPoint(x: point.x + along.x * far + across.x * aside, y: point.y + along.y * far + across.y * aside)
        }
        // Room for the letters.
        if isWritten(bond.from) { start = move(start, fontSize * 0.6, 0) }
        if isWritten(bond.to) { end = move(end, -fontSize * 0.6, 0) }
        ink.set()
        let path = UIBezierPath()
        path.lineWidth = fontSize * 0.08
        path.lineCapStyle = .round
        func line(_ aside: CGFloat, shorter: CGFloat = 0) {
            path.move(to: move(start, shorter, aside))
            path.addLine(to: move(end, -shorter, aside))
        }
        let gap = fontSize * 0.28
        if bond.wedge > 0 {
            path.move(to: start)
            path.addLine(to: move(end, 0, gap / 2))
            path.addLine(to: move(end, 0, -gap / 2))
            path.close()
            path.fill()
        } else if bond.wedge < 0 {
            let far = hypot(end.x - start.x, end.y - start.y)
            for step in 1...6 {
                let part = CGFloat(step) / 6
                path.move(to: move(start, far * part, gap / 2 * part))
                path.addLine(to: move(start, far * part, -gap / 2 * part))
            }
        } else if bond.order == 2, bond.side == 0 {
            line(gap / 2)
            line(-gap / 2)
        } else {
            line(0)
            // Inside the ring.
            if bond.order == 2 { line(gap * bond.side, shorter: fontSize * 0.2) }
            if bond.order == 3 { line(gap); line(-gap) }
        }
        path.stroke()
    }

    private func write(_ index: Int, _ points: [CGPoint], _ fontSize: CGFloat, _ color: UIColor) {
        let atom = atoms[index]
        func small(_ number: Int, _ digits: String) -> String {
            String(String(number).compactMap(\.wholeNumberValue).map { Array(digits)[$0] })
        }
        var hydrogens = atom.hydrogens > 0 ? "H" : ""
        if atom.hydrogens > 1 { hydrogens += small(atom.hydrogens, "₀₁₂₃₄₅₆₇₈₉") }
        var charge = abs(atom.charge) > 1 ? small(abs(atom.charge), "⁰¹²³⁴⁵⁶⁷⁸⁹") : ""
        if atom.charge != 0 { charge += atom.charge > 0 ? "⁺" : "⁻" }
        let side = hydrogenSide(of: index)
        let font: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: fontSize), .foregroundColor: color]
        let symbol = (atom.label as NSString).size(withAttributes: font)
        var corner = CGPoint(x: points[index].x - symbol.width / 2, y: points[index].y - symbol.height / 2)
        var text = atom.label + charge
        switch side {
        case .right: text = atom.label + hydrogens + charge
        case .left:
            text = hydrogens + text
            corner.x -= (hydrogens as NSString).size(withAttributes: font).width
        case .above, .below:
            let line = CGPoint(x: corner.x, y: corner.y + (side == .above ? -0.9 : 0.9) * fontSize)
            (hydrogens as NSString).draw(at: line, withAttributes: font)
        }
        (text as NSString).draw(at: corner, withAttributes: font)
    }
}

/// A structure that was read from handwriting but is not on the page yet, or one from the page, which has its id.
struct StructureDraft: Identifiable {
    var id = UUID()
    /// Only of what was just read, like `area`.
    var handwriting: Data?
    var area: CGRect?
    /// The middle of a new one on the page.
    var point: CGPoint?
    let structure: Structure
    /// What the AI was not sure about.
    var uncertain: [String] = []
}

/// What can be touched in the structure.
private enum Part: Hashable {
    case atom(Int), bond(Int), ring(Int)
}

/// How the structure is corrected. The raw values are saved.
private enum Way: String, CaseIterable {
    case touch, draw
}

/// What a touch does.
private enum Tool: Equatable {
    case line, erase, charge(Int), element(String), group(String)
}

/// Letters that are being written on an atom, in the places of the screen.
private struct Word {
    let atom: Int
    var strokes: [[CGPoint]]
    var area: CGRect { bounds(of: strokes.flatMap { $0 }) }
}

private func bounds(of points: [CGPoint]) -> CGRect {
    points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
}

/// Back and forth at least five times, more often than in any letter.
func isScribble(_ line: [CGPoint]) -> Bool {
    func turns(_ places: [CGFloat]) -> Int {
        guard let low = places.min(), let high = places.max(), high - low > 8 else { return 0 }
        // Small movements are only the hand.
        let swing = 0.4 * (high - low)
        var (count, direction, far) = (0, CGFloat(0), places[0])
        for place in places {
            if direction == 0 {
                if abs(place - far) > swing { (direction, far) = (place > far ? 1 : -1, place) }
            } else if (place - far) * direction > 0 {
                far = place
            } else if (far - place) * direction > swing {
                (count, direction, far) = (count + 1, -direction, place)
            }
        }
        return count
    }
    return max(turns(line.map(\.x)), turns(line.map(\.y))) >= 4
}

/// Shows the handwriting, if there is any, beside the structure, which is corrected by drawing on it.
struct StructureView: View {
    let draft: StructureDraft
    let onInsert: (Structure) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var steps: [Step]
    @AppStorage("structureWay") private var way = Way.draw
    /// Chosen below the structure, only for touching.
    @State private var brush = Tool.line
    @State private var isErasing = false
    /// The atom or ring whose menu is open.
    @State private var menu: Part?
    @State private var stroke: [CGPoint] = []
    @State private var words: [Word] = []
    /// Reads the words when the hand rests.
    @State private var pause: Task<Void, Never>?
    @State private var isUnread = false
    /// How far the handle has turned it so far.
    @State private var angle = CGFloat(0)

    private struct Step {
        let structure: Structure
        let rings: [[Int]]

        @MainActor init(_ structure: Structure) {
            self.structure = structure
            rings = Chemistry.rings(of: structure)
        }
    }

    private var structure: Structure {
        let now = steps[steps.count - 1].structure
        return angle == 0 ? now : now.turned(by: angle)
    }
    private var rings: [[Int]] { steps[steps.count - 1].rings }
    private var isNew: Bool { draft.handwriting != nil }
    private var isEmpty: Bool { structure.atoms.isEmpty }
    private var tool: Tool { isErasing ? .erase : way == .draw ? .line : brush }

    init(draft: StructureDraft, onInsert: @escaping (Structure) -> Void) {
        self.draft = draft
        self.onInsert = onInsert
        // What was drawn on the page can be undone too.
        let isStarted = draft.point != nil && !draft.structure.atoms.isEmpty
        _steps = State(initialValue: (isStarted ? [Step(.empty)] : []) + [Step(draft.structure)])
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if let handwriting = draft.handwriting {
                        column("내 필기") { picture(of: handwriting) }
                        Divider()
                    }
                    column(isNew ? "읽은 구조" : "구조식") {
                        VStack(spacing: 0) {
                            GeometryReader { editor(in: $0.size) }
                            Divider()
                            palette
                        }
                    }
                }
                Divider()
                notes.padding()
            }
            .navigationTitle(isNew ? "구조식 확인" : draft.point == nil ? "구조식 편집" : "구조식 그리기")
            .navigationBarTitleDisplayMode(.inline)
            .onPencilDoubleTap { _ in toggleEraser() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("되돌리기", systemImage: "arrow.uturn.backward") {
                        if words.isEmpty { steps.removeLast() }
                        forgetWriting()
                    }
                    .disabled(steps.count == 1 && words.isEmpty)
                    Button(isNew ? "노트에 넣기" : "완료") {
                        // Also what was written just now.
                        guard readWords() else { return }
                        onInsert(structure)
                        dismiss()
                    }
                    .disabled(isEmpty)
                }
            }
        }
    }

    private func column(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack {
            Text(title).font(.headline).foregroundStyle(.black).padding(.top)
            content().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.white)
        // Also the tools stay readable on white.
        .environment(\.colorScheme, .light)
    }

    @ViewBuilder private func picture(of handwriting: Data) -> some View {
        if let image = UIImage(data: handwriting) {
            Image(uiImage: image).resizable().scaledToFit().padding(24).accessibilityLabel("내 필기")
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(hint)
            if isUnread {
                Label("쓴 글자를 읽지 못했습니다. 원자를 터치해서 고르거나 다시 쓰세요.", systemImage: "questionmark.circle.fill")
                    .foregroundStyle(.orange)
            }
            ForEach(structure.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
            ForEach(draft.uncertain, id: \.self) { part in
                Label("AI가 확신하지 못함: \(part)", systemImage: "questionmark.circle.fill").foregroundStyle(.orange)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A double bond between two rings.
    private var hasSharedBond: Bool {
        structure.bonds.contains { bond in
            bond.order == 2 && rings.filter { $0.contains(bond.from) && $0.contains(bond.to) }.count > 1
        }
    }

    private var hint: String {
        if isEmpty {
            return "첫 선을 그으세요. 지그재그로 그으면 사슬이 되고, 이어서 닫으면 고리가 됩니다. 빈 곳을 터치하면 탄소 하나로 시작합니다."
        }
        switch tool {
        case .erase: return "지울 원자나 선을 터치하거나, 여러 개를 한 번에 문질러 지우세요."
        case .charge: return "전하를 바꿀 원자를 터치하세요."
        case .element: return "원자를 터치하면 이 원소로 바뀌고, 원자에서 끌면 새로 붙습니다."
        case .group: return "끝에 있는 원자를 터치하면 이 묶음으로 바뀌고, 다른 원자를 터치하거나 원자에서 끌면 새로 붙습니다."
        case .line: break
        }
        return (isNew ? "필기와 같은지 비교하세요. " : "")
            + "원자나 고리 안의 숫자를 터치하면 바꿀 수 있고, 선을 터치하면 단일·이중·삼중으로 바뀝니다. "
            + (hasSharedBond ? "두 고리 사이의 이중결합은 터치하면 안쪽 선이 다른 고리로 옮겨집니다. " : "")
            + (way == .touch ? "원자에서 끌면 새로 붙습니다."
                : "원자에서 선을 그으면 새로 붙고, 원자 위에 N이나 OH처럼 쓰면 바뀝니다. 지그재그로 덧칠하면 지워집니다.")
    }

    private var palette: some View {
        VStack(spacing: 4) {
            row {
                Picker("편집 방식", selection: $way) {
                    Text("터치").tag(Way.touch)
                    Text("그리기").tag(Way.draw)
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
                .onChange(of: way) { forgetWriting() }
                choice("지우개", icon: "eraser", isOn: isErasing) { toggleEraser() }
                choice("모양 정리", icon: "sparkles") { change("clean", 0) }
            }
            if isEmpty {
                row {
                    ForEach([("벤젠", "c1ccccc1"), ("사이클로헥세인", "C1CCCCC1"), ("사이클로펜테인", "C1CCCC1")], id: \.0) { ring in
                        choice(ring.0) { start(with: Chemistry.read(ring.1)) }
                    }
                }
            }
            if way == .touch {
                row {
                    toolButton("선", .line)
                    toolButton("전하 +1", .charge(1))
                    toolButton("전하 −1", .charge(-1))
                    ForEach(AtomLabel.elements, id: \.self) { toolButton($0, .element($0)) }
                }
                row { ForEach(AtomLabel.groups, id: \.0) { toolButton($0.0, .group($0.1)) } }
            }
        }
        .foregroundStyle(.black)
        .padding(.vertical, 8)
    }

    private func row(@ViewBuilder content: () -> some View) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 4, content: content).padding(.horizontal, 12) }
    }

    private func toolButton(_ name: String, _ kind: Tool) -> some View {
        choice(name, isOn: tool == kind) {
            brush = kind
            isErasing = false
        }
    }

    private func choice(_ name: String, icon: String? = nil, isOn: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button {
            forgetWriting()
            action()
        } label: {
            Group {
                if let icon { Label(name, systemImage: icon) } else { Text(name) }
            }
            .frame(minWidth: 28)
            .padding(.horizontal, 8)
            .frame(height: 44)
            .background(isOn ? Color.blue.opacity(0.2) : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Turns the structure around its middle, like the one of the shapes on the page.
    @ViewBuilder private func turnHandle(fontSize: CGFloat, in room: CGSize) -> some View {
        let now = steps[steps.count - 1].structure
        let size = now.size(fontSize: fontSize)
        let middle = CGPoint(x: room.width / 2, y: room.height / 2)
        let x = -size.width / 2 - 8
        let y = size.height / 2 + 8
        if angle != 0 {
            Rectangle().stroke(.blue, lineWidth: 1).frame(width: -2 * x, height: 2 * y)
                .rotationEffect(.radians(angle)).position(middle).allowsHitTesting(false)
            Text("\(Int((angle * 180 / .pi).rounded()))°")
                .font(.callout.monospacedDigit().bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.blue, in: .rect(cornerRadius: 6))
                .position(x: middle.x, y: 20)
        }
        Image(systemName: "arrow.clockwise")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(.blue, in: .circle)
            .frame(width: 44, height: 44)
            .contentShape(.circle)
            .accessibilityElement()
            .accessibilityLabel("회전 손잡이")
            .accessibilityAdjustableAction { change("turn", 0, $0 == .increment ? 15 : -15) }
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("sheet"))
                    .onChanged { drag in
                        forgetWriting()
                        func direction(_ point: CGPoint) -> CGFloat { atan2(point.y - middle.y, point.x - middle.x) }
                        angle = remainder(levelTurn(direction(drag.location) - direction(drag.startLocation), from: now.slant), 2 * .pi)
                    }
                    .onEnded { _ in
                        let degrees = Double(angle) * 180 / .pi
                        angle = 0
                        if degrees != 0, let turned = Chemistry.change(now, "turn", 0, degrees) { steps.append(Step(turned)) }
                    })
            .position(x: middle.x + x * cos(angle) - y * sin(angle), y: middle.y + x * sin(angle) + y * cos(angle))
    }

    private func start(with new: Structure?) {
        if let new { steps.append(Step(new)) }
    }

    /// One atom, or what was chosen below.
    private func startWithTouch() {
        switch tool {
        case .erase: break
        case .group(let group): start(with: Chemistry.read(group))
        case .element(let symbol): start(with: Chemistry.read("C").flatMap { Chemistry.change($0, "element", 0, symbol) })
        case .line, .charge: start(with: Chemistry.read("C"))
        }
    }

    private func toggleEraser() {
        forgetWriting()
        isErasing.toggle()
    }

    @ViewBuilder private func options(for part: Part) -> some View {
        switch part {
        case .atom(let index): atomOptions(index)
        // Asked once more while it closes, when the ring can be gone.
        case .ring(let index): if rings.indices.contains(index) { ringOptions(index) }
        case .bond: EmptyView()
        }
    }

    private func atomOptions(_ index: Int) -> some View {
        let isEnd = structure.bonds.filter { $0.from == index || $0.to == index }.count == 1
        let columns = Array(repeating: GridItem(.fixed(60), spacing: 6), count: 5)
        return VStack(alignment: .leading, spacing: 10) {
            Text("이 원자를 바꾸기").font(.headline)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(AtomLabel.elements, id: \.self) { symbol in option(symbol) { change("element", index, symbol) } }
            }
            Text(isEnd ? "이 자리를 바꾸기" : "이 원자에 붙이기").font(.headline)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(AtomLabel.groups, id: \.0) { group in option(group.0) { change("group", index, group.1) } }
            }
            Divider()
            HStack(spacing: 6) {
                option("전하 +1") { change("charge", index, 1) }
                option("전하 −1") { change("charge", index, -1) }
                option("지우기") { change("removeAtom", index) }
            }
        }
        .padding()
        .frame(width: 356)
    }

    private func ringOptions(_ index: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("고리 크기").font(.headline)
            HStack(spacing: 6) {
                ForEach(3..<8) { size in
                    option("\(size)각형") { change("ring", index, size) }
                        .disabled(size == rings[index].count || Chemistry.change(structure, "ring", index, size) == nil)
                }
            }
        }
        .padding()
        .frame(width: 400)
    }

    private func option(_ name: String, _ action: @escaping () -> Void) -> some View {
        Button {
            menu = nil
            action()
        } label: {
            Text(name).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity).frame(height: 44).contentShape(.rect)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle)
        .controlSize(.mini)
    }

    private func editor(in room: CGSize) -> some View {
        let unit = structure.size(fontSize: 1)
        // All of it stays in view with the handle, so that dragging never has to scroll.
        let fontSize = max(min((room.width - 60) / unit.width, (room.height - 60) / unit.height, 36), 8)
        let size = structure.size(fontSize: fontSize)
        let corner = CGPoint(x: (room.width - size.width) / 2, y: (room.height - size.height) / 2)
        let sheet = Sheet(
            points: structure.points(fontSize: fontSize).map { CGPoint(x: $0.x + corner.x, y: $0.y + corner.y) }, fontSize: fontSize)
        let picture = UIGraphicsImageRenderer(size: size).image { _ in
            structure.draw(in: CGRect(origin: .zero, size: size), fontSize: fontSize, marksErrors: true)
        }
        return ZStack(alignment: .topLeading) {
            Image(uiImage: picture).offset(x: corner.x, y: corner.y).accessibilityHidden(true)
            if let line = newBond(of: stroke, on: sheet) {
                Path { path in
                    path.move(to: sheet.points[line.from])
                    path.addLine(to: line.end)
                }
                .stroke(.blue, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                Circle().fill(.blue.opacity(0.3)).frame(width: fontSize * 1.2, height: fontSize * 1.2).position(line.end)
            } else if isErasing {
                Path { $0.addLines(stroke) }
                    .stroke(.gray.opacity(0.3), style: StrokeStyle(lineWidth: 16, lineCap: .round, lineJoin: .round))
            } else if way == .draw || isEmpty {
                Path { $0.addLines(stroke) }.stroke(.blue, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
            Path { path in
                for line in words.flatMap(\.strokes) { path.addLines(line) }
            }
            .stroke(.blue, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            ForEach(rings.indices, id: \.self) { index in
                Text("\(rings[index].count)")
                    .font(.caption)
                    .foregroundStyle(.blue)
                    .frame(width: 24, height: 24)
                    .background(.blue.opacity(0.1), in: .circle)
                    .position(middle(of: rings[index], sheet))
                    .accessibilityHidden(true)
                part("고리 \(index + 1), \(rings[index].count)각형", .ring(index), on: sheet)
            }
            ForEach(structure.atoms.indices, id: \.self) { index in
                part("원자 \(index + 1), \(structure.atoms[index].label)", .atom(index), on: sheet)
            }
            ForEach(structure.bonds.indices, id: \.self) { index in
                part("결합 \(index + 1), \(structure.bonds[index].order)중", .bond(index), on: sheet)
            }
            if !isEmpty { turnHandle(fontSize: fontSize, in: room) }
        }
        .frame(width: room.width, height: room.height, alignment: .topLeading)
        .coordinateSpace(.named("sheet"))
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if stroke.first != value.startLocation {
                        pause?.cancel()
                        stroke = [value.startLocation]
                    }
                    stroke.append(value.location)
                }
                .onEnded { _ in finish(on: sheet) })
    }

    /// Where the atoms are on the screen.
    private struct Sheet {
        let points: [CGPoint]
        let fontSize: CGFloat
        /// Fingers are wide, also when the structure is small.
        var reach: CGFloat { max(fontSize, 24) }

        func atom(near point: CGPoint, within far: CGFloat = 1) -> Int? {
            let nearest = points.indices
                .map { (index: $0, distance: hypot(points[$0].x - point.x, points[$0].y - point.y)) }
                .min { $0.distance < $1.distance }
            guard let nearest, nearest.distance < reach * far else { return nil }
            return nearest.index
        }
    }

    private func middle(of atoms: [Int], _ sheet: Sheet) -> CGPoint {
        let sum = atoms.reduce(CGPoint.zero) { CGPoint(x: $0.x + sheet.points[$1].x, y: $0.y + sheet.points[$1].y) }
        return CGPoint(x: sum.x / CGFloat(atoms.count), y: sum.y / CGFloat(atoms.count))
    }

    private func place(of part: Part, on sheet: Sheet) -> CGPoint {
        switch part {
        case .atom(let index): sheet.points[index]
        case .bond(let index): middle(of: [structure.bonds[index].from, structure.bonds[index].to], sheet)
        case .ring(let index): middle(of: rings[index], sheet)
        }
    }

    /// The touches go to the sheet. This is what VoiceOver finds and where the menu opens.
    private func part(_ name: String, _ part: Part, on sheet: Sheet) -> some View {
        Color.clear.frame(width: 24, height: 24)
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { touch(part) }
            .allowsHitTesting(false)
            .popover(isPresented: Binding(get: { menu == part }, set: { if !$0, menu == part { menu = nil } })) {
                options(for: part).environment(\.colorScheme, .light).presentationBackground(.white)
            }
            .position(place(of: part, on: sheet))
    }

    /// The bond that a line draws: to another atom, or to a new one. Letters stay around their atom.
    private func newBond(of stroke: [CGPoint], on sheet: Sheet) -> (from: Int, to: Int?, angle: CGFloat, end: CGPoint)? {
        switch tool {
        case .erase, .charge: return nil
        case .line, .element, .group: break
        }
        guard let first = stroke.first, let last = stroke.last, let from = sheet.atom(near: first) else { return nil }
        let start = sheet.points[from]
        let length = zip(stroke, stroke.dropFirst()).reduce(CGFloat(0)) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        guard hypot(last.x - start.x, last.y - start.y) > 1.2 * sheet.fontSize,
              length < 1.3 * hypot(last.x - first.x, last.y - first.y) else { return nil }
        if let to = sheet.atom(near: last), to != from { return (from, to, 0, sheet.points[to]) }
        let step = CGFloat.pi / 12
        // Measured from another bond, because the structure can be turned.
        let other = structure.bonds.first { $0.from == from || $0.to == from }.map { sheet.points[$0.from == from ? $0.to : $0.from] }
        let base = other.map { atan2($0.y - start.y, $0.x - start.x) } ?? 0
        let angle = base + ((atan2(last.y - start.y, last.x - start.x) - base) / step).rounded() * step
        let far = 2 * sheet.fontSize
        return (from, nil, angle, CGPoint(x: start.x + far * cos(angle), y: start.y + far * sin(angle)))
    }

    private func finish(on sheet: Sheet) {
        let line = stroke
        stroke = []
        guard !line.isEmpty else { return }
        let area = bounds(of: line), center = CGPoint(x: area.midX, y: area.midY)
        let isLong = max(area.width, area.height) > 12
        if isEmpty {
            if isLong, !isErasing { start(with: Chemistry.read(line)) } else { startWithTouch() }
            return
        }
        if isLong, isErasing || way == .draw && isScribble(line) {
            // Letters that were not read yet go first.
            if let index = words.firstIndex(where: { $0.area.insetBy(dx: -12, dy: -12).contains(center) }) {
                words.remove(at: index)
            } else {
                erase(under: line, on: sheet)
            }
            return readSoon()
        }
        if let bond = newBond(of: line, on: sheet) {
            if let to = bond.to {
                change("connect", bond.from, to)
            } else {
                var new: [String: Any] = ["group": "C", "angle": Double(bond.angle)]
                if case .element(let symbol) = tool { new["element"] = symbol }
                if case .group(let group) = tool { new["group"] = group }
                change("attach", bond.from, new)
            }
            return readSoon()
        }
        let room = -sheet.fontSize
        if let index = words.firstIndex(where: { $0.area.insetBy(dx: room, dy: room).contains(center) }) {
            words[index].strokes.append(line)
            return readSoon()
        }
        guard isLong else {
            // After reading, the parts are in other places.
            if !words.isEmpty { readWords() } else if let part = self.part(at: center, on: sheet) { touch(part) }
            return
        }
        if way == .draw, let atom = sheet.atom(near: center, within: 1.5) {
            isUnread = false
            if let index = words.firstIndex(where: { $0.atom == atom }) {
                words[index].strokes.append(line)
            } else {
                words.append(Word(atom: atom, strokes: [line]))
            }
        }
        readSoon()
    }

    private func erase(under line: [CGPoint], on sheet: Sheet) {
        func isNear(_ point: CGPoint) -> Bool {
            zip(line, line.dropFirst()).contains { a, b in
                let (x, y) = (b.x - a.x, b.y - a.y)
                let part = min(max(((point.x - a.x) * x + (point.y - a.y) * y) / max(x * x + y * y, 0.01), 0), 1)
                return hypot(a.x + part * x - point.x, a.y + part * y - point.y) < 0.4 * sheet.fontSize
            }
        }
        let atoms = sheet.points.indices.filter { isNear(sheet.points[$0]) }
        let bonds = structure.bonds.indices.filter { index in
            let (a, b) = (sheet.points[structure.bonds[index].from], sheet.points[structure.bonds[index].to])
            return ([0.3, 0.5, 0.7] as [CGFloat]).contains { isNear(CGPoint(x: a.x + $0 * (b.x - a.x), y: a.y + $0 * (b.y - a.y))) }
        }
        if !atoms.isEmpty || !bonds.isEmpty { change("erase", 0, ["atoms": atoms, "bonds": bonds]) }
    }

    private func part(at point: CGPoint, on sheet: Sheet) -> Part? {
        let parts = structure.atoms.indices.map(Part.atom) + structure.bonds.indices.map(Part.bond) + rings.indices.map(Part.ring)
        let nearest = parts
            .map { part in
                let place = self.place(of: part, on: sheet)
                return (part: part, distance: hypot(place.x - point.x, place.y - point.y))
            }
            .min { $0.distance < $1.distance }
        guard let nearest, nearest.distance < sheet.reach else { return nil }
        return nearest.part
    }

    private func touch(_ part: Part) {
        isUnread = false
        switch part {
        case .atom(let index):
            switch tool {
            case .line: menu = part
            case .erase: change("removeAtom", index)
            case .charge(let by): change("charge", index, by)
            case .element(let symbol): change("element", index, symbol)
            case .group(let group): change("group", index, group)
            }
        case .bond(let index):
            switch tool {
            case .erase: change("removeBond", index)
            case .charge: break
            case .line, .element, .group: change("nextOrder", index)
            }
        case .ring: if !isErasing { menu = part }
        }
    }

    private func readSoon() {
        guard !words.isEmpty else { return }
        pause = Task {
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { readWords() }
        }
    }

    private func forgetWriting() {
        pause?.cancel()
        words = []
        isUnread = false
    }

    /// False when something could not be read.
    @discardableResult private func readWords() -> Bool {
        let written = words
        forgetWriting()
        // From the last atom, because a group that takes the place of an atom moves up the atoms after it.
        for word in written.sorted(by: { $0.atom > $1.atom }) {
            if let label = AtomLabel.change(for: word.strokes) {
                change(label.name, word.atom, label.value)
            } else {
                isUnread = true
                if written.count == 1 { menu = .atom(word.atom) }
            }
        }
        return !isUnread
    }

    private func change(_ name: String, _ index: Int, _ value: Any = 0) {
        if let changed = Chemistry.change(structure, name, index, value) { steps.append(Step(changed)) }
    }
}
