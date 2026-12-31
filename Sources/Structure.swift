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

    /// Nil when nothing would be left.
    static func change(_ structure: Structure, _ name: String, _ index: Int, _ value: Any = 0) -> Structure? {
        call("change", [structure.molfile, name, index, value])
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
    func draw(in frame: CGRect, fontSize: CGFloat, marksErrors: Bool = false) {
        let points = self.points(fontSize: fontSize).map { CGPoint(x: $0.x + frame.minX, y: $0.y + frame.minY) }
        for bond in bonds { draw(bond, points, fontSize) }
        for index in atoms.indices {
            let color: UIColor = marksErrors && atoms[index].hasTooManyBonds ? .systemRed : .black
            if isWritten(index) {
                write(index, points, fontSize, color)
            } else if color != .black {
                color.setFill()
                UIBezierPath(arcCenter: points[index], radius: fontSize / 4, startAngle: 0, endAngle: 2 * .pi, clockwise: true).fill()
            }
        }
    }

    private func draw(_ bond: Bond, _ points: [CGPoint], _ fontSize: CGFloat) {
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
        UIColor.black.set()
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
        // The hydrogens go to the side without bonds, such as in HO–.
        let others = bonds.compactMap { $0.from == index ? $0.to : $0.to == index ? $0.from : nil }
        let lean: CGFloat = others.reduce(0) { $0 + atoms[$1].x - atom.x }
        let isFlipped = lean > 0.1
        let font: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: fontSize), .foregroundColor: color]
        let symbol = (atom.label as NSString).size(withAttributes: font)
        let before = isFlipped ? (hydrogens as NSString).size(withAttributes: font).width : 0
        let text = isFlipped ? hydrogens + atom.label + charge : atom.label + hydrogens + charge
        let corner = CGPoint(x: points[index].x - symbol.width / 2 - before, y: points[index].y - symbol.height / 2)
        (text as NSString).draw(at: corner, withAttributes: font)
    }
}

/// A structure that was read from handwriting but is not on the page yet, or one from the page, which has its id.
struct StructureDraft: Identifiable {
    var id = UUID()
    /// Only of what was just read, like `area`.
    var handwriting: Data?
    var area: CGRect?
    let structure: Structure
    /// What the AI was not sure about.
    var uncertain: [String] = []
}

/// What touching the structure does.
private enum Brush: Hashable {
    case line, erase
    case charge(Int)
    case element(String)
    /// As SMILES that begin with the atom that gets the bond.
    case group(String)
}

/// Shows the handwriting, if there is any, beside the structure, which is corrected by drawing on it.
struct StructureView: View {
    let draft: StructureDraft
    let onInsert: (Structure) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var steps: [Structure]
    @State private var brush = Brush.line
    @GestureState private var drag: DragGesture.Value?

    private let symbols = ["C", "N", "O", "S", "P", "F", "Cl", "Br", "I", "B", "Si", "H"]
    private let groups = [
        ("CH₃", "C"), ("C₂H₅", "CC"), ("OH", "O"), ("OCH₃", "OC"), ("NH₂", "N"), ("NO₂", "[N+](=O)[O-]"), ("CN", "C#N"),
        ("CHO", "C=O"), ("COOH", "C(=O)O"), ("CF₃", "C(F)(F)F"), ("C₆H₅", "c1ccccc1")
    ]
    private var structure: Structure { steps[steps.count - 1] }
    private var isNew: Bool { draft.handwriting != nil }

    init(draft: StructureDraft, onInsert: @escaping (Structure) -> Void) {
        self.draft = draft
        self.onInsert = onInsert
        _steps = State(initialValue: [draft.structure])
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
            .navigationTitle(isNew ? "구조식 확인" : "구조식 편집")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("되돌리기", systemImage: "arrow.uturn.backward") { steps.removeLast() }
                        .disabled(steps.count == 1)
                    Button(isNew ? "노트에 넣기" : "완료") {
                        onInsert(structure)
                        dismiss()
                    }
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

    private var hint: String {
        switch brush {
        case .line: (isNew ? "필기와 같은지 비교하세요. " : "") + "원자에서 끌면 선이 그려지고, 선을 터치하면 단일·이중·삼중으로 바뀝니다."
        case .erase: "지울 원자나 선을 터치하세요."
        case .charge: "전하를 바꿀 원자를 터치하세요."
        case .element: "원자를 터치하면 이 원소로 바뀌고, 원자에서 끌면 새로 붙습니다."
        case .group: "끝에 있는 원자를 터치하면 이 묶음으로 바뀌고, 다른 원자를 터치하거나 원자에서 끌면 새로 붙습니다."
        }
    }

    private var palette: some View {
        VStack(spacing: 4) {
            row {
                tool("선", .line, icon: "pencil.line")
                tool("지우개", .erase, icon: "eraser")
                tool("전하 +1", .charge(1), icon: "plus.circle")
                tool("전하 −1", .charge(-1), icon: "minus.circle")
                Button("모양 정리") { change("clean", 0) }.padding(.horizontal, 8).frame(height: 44)
            }
            row { ForEach(symbols, id: \.self) { tool($0, .element($0)) } }
            row { ForEach(groups, id: \.0) { tool($0.0, .group($0.1)) } }
        }
        .padding(.vertical, 8)
    }

    private func row(@ViewBuilder content: () -> some View) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 4, content: content).padding(.horizontal, 12) }
    }

    private func tool(_ name: String, _ kind: Brush, icon: String? = nil) -> some View {
        Button { brush = kind } label: {
            Group {
                if let icon { Image(systemName: icon) } else { Text(name) }
            }
            .frame(minWidth: 28)
            .padding(.horizontal, 8)
            .frame(height: 44)
            .background(brush == kind ? Color.blue.opacity(0.2) : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .foregroundStyle(.black)
        .accessibilityLabel(name)
        .accessibilityAddTraits(brush == kind ? .isSelected : [])
    }

    private func editor(in room: CGSize) -> some View {
        let unit = structure.size(fontSize: 1)
        // All of it stays in view, so that dragging never has to scroll.
        let fontSize = max(min((room.width - 32) / unit.width, (room.height - 32) / unit.height, 36), 8)
        let size = structure.size(fontSize: fontSize)
        let corner = CGPoint(x: (room.width - size.width) / 2, y: (room.height - size.height) / 2)
        let sheet = Sheet(
            points: structure.points(fontSize: fontSize).map { CGPoint(x: $0.x + corner.x, y: $0.y + corner.y) }, fontSize: fontSize)
        let picture = UIGraphicsImageRenderer(size: size).image { _ in
            structure.draw(in: CGRect(origin: .zero, size: size), fontSize: fontSize, marksErrors: true)
        }
        return ZStack(alignment: .topLeading) {
            Image(uiImage: picture).offset(x: corner.x, y: corner.y).accessibilityHidden(true)
            if let drag, let line = newBond(of: drag, on: sheet) {
                Path { path in
                    path.move(to: sheet.points[line.from])
                    path.addLine(to: line.end)
                }
                .stroke(.blue, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                Circle().fill(.blue.opacity(0.3)).frame(width: fontSize * 1.2, height: fontSize * 1.2).position(line.end)
            }
            ForEach(structure.atoms.indices, id: \.self) { index in
                part("원자 \(index + 1), \(structure.atoms[index].label)", at: sheet.points[index]) { touchAtom(index) }
            }
            ForEach(structure.bonds.indices, id: \.self) { index in
                part("결합 \(index + 1), \(structure.bonds[index].order)중", at: middle(index, sheet)) { touchBond(index) }
            }
        }
        .frame(width: room.width, height: room.height, alignment: .topLeading)
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($drag) { value, drag, _ in drag = value }
                .onEnded { finish($0, on: sheet) })
    }

    /// Where the atoms are on the screen.
    private struct Sheet {
        let points: [CGPoint]
        let fontSize: CGFloat
        /// Fingers are wide, also when the structure is small.
        var reach: CGFloat { max(fontSize, 24) }

        func atom(near point: CGPoint) -> (index: Int, distance: CGFloat)? {
            let nearest = points.indices
                .map { (index: $0, distance: hypot(points[$0].x - point.x, points[$0].y - point.y)) }
                .min { $0.distance < $1.distance }
            guard let nearest, nearest.distance < reach else { return nil }
            return nearest
        }
    }

    private func middle(_ bond: Int, _ sheet: Sheet) -> CGPoint {
        let (a, b) = (sheet.points[structure.bonds[bond].from], sheet.points[structure.bonds[bond].to])
        return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }

    /// The touches go to the sheet, this is what VoiceOver finds.
    private func part(_ name: String, at point: CGPoint, action: @escaping () -> Void) -> some View {
        Color.clear.frame(width: 24, height: 24)
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
            .position(point)
            .allowsHitTesting(false)
    }

    /// The bond that a drag draws: to another atom, or to a new one.
    private func newBond(of drag: DragGesture.Value, on sheet: Sheet) -> (from: Int, to: Int?, angle: CGFloat, end: CGPoint)? {
        switch brush {
        case .line, .element, .group: break
        case .erase, .charge: return nil
        }
        guard hypot(drag.translation.width, drag.translation.height) > 12,
              let from = sheet.atom(near: drag.startLocation)?.index else { return nil }
        let start = sheet.points[from]
        if let to = sheet.atom(near: drag.location)?.index {
            guard to != from else { return nil }
            return (from, to, 0, sheet.points[to])
        }
        let step = CGFloat.pi / 12
        let angle = (atan2(drag.location.y - start.y, drag.location.x - start.x) / step).rounded() * step
        let length = 2 * sheet.fontSize
        return (from, nil, angle, CGPoint(x: start.x + length * cos(angle), y: start.y + length * sin(angle)))
    }

    private func finish(_ drag: DragGesture.Value, on sheet: Sheet) {
        if let line = newBond(of: drag, on: sheet) {
            if let to = line.to { return change("connect", line.from, to) }
            var new: [String: Any] = ["group": "C", "angle": Double(line.angle)]
            if case .element(let symbol) = brush { new["element"] = symbol }
            if case .group(let group) = brush { new["group"] = group }
            return change("attach", line.from, new)
        }
        guard hypot(drag.translation.width, drag.translation.height) <= 12 else { return }
        let point = drag.startLocation
        let atom = sheet.atom(near: point)
        let bond = structure.bonds.indices
            .map { (index: $0, distance: hypot(middle($0, sheet).x - point.x, middle($0, sheet).y - point.y)) }
            .min { $0.distance < $1.distance }
        if let bond, bond.distance < min(atom?.distance ?? .infinity, sheet.reach) {
            touchBond(bond.index)
        } else if let atom {
            touchAtom(atom.index)
        }
    }

    private func touchAtom(_ index: Int) {
        switch brush {
        case .line: break
        case .erase: change("removeAtom", index)
        case .charge(let by): change("charge", index, by)
        case .element(let symbol): change("element", index, symbol)
        case .group(let group): change("group", index, group)
        }
    }

    private func touchBond(_ index: Int) {
        switch brush {
        case .charge: break
        case .erase: change("removeBond", index)
        case .line, .element, .group: change("nextOrder", index)
        }
    }

    private func change(_ name: String, _ index: Int, _ value: Any = 0) {
        if let changed = Chemistry.change(structure, name, index, value) { steps.append(changed) }
    }
}
