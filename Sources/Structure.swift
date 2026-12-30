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

/// A structure that was read from handwriting but is not on the page yet.
struct StructureDraft: Identifiable {
    let id = UUID()
    let handwriting: Data
    let area: CGRect
    let structure: Structure
    /// What the AI was not sure about.
    let uncertain: [String]
}

/// Shows the handwriting beside what was read, where atoms and bonds can be corrected by touching them.
struct StructureView: View {
    let draft: StructureDraft
    let onInsert: (Structure) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var steps: [Structure]
    /// The atom that the next touched one gets a bond to.
    @State private var connecting: Int?

    private let fontSize: CGFloat = 32
    private let symbols = ["C", "N", "O", "S", "P", "F", "Cl", "Br", "I", "B", "Si", "H"]
    /// As SMILES that begin with the atom that gets the bond.
    private let groups = [
        ("CH₃", "C"), ("C₂H₅", "CC"), ("OH", "O"), ("OCH₃", "OC"), ("NH₂", "N"), ("NO₂", "[N+](=O)[O-]"), ("CN", "C#N"),
        ("CHO", "C=O"), ("COOH", "C(=O)O"), ("CF₃", "C(F)(F)F"), ("C₆H₅", "c1ccccc1")
    ]
    private var structure: Structure { steps[steps.count - 1] }

    init(draft: StructureDraft, onInsert: @escaping (Structure) -> Void) {
        self.draft = draft
        self.onInsert = onInsert
        _steps = State(initialValue: [draft.structure])
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    column("내 필기") { handwriting }
                    Divider()
                    column("읽은 구조") { ScrollView([.horizontal, .vertical]) { editor.padding(24) } }
                }
                Divider()
                notes.padding()
            }
            .navigationTitle("구조식 확인")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("되돌리기", systemImage: "arrow.uturn.backward") {
                        steps.removeLast()
                        connecting = nil
                    }
                    .disabled(steps.count == 1)
                    Button("노트에 넣기") {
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
    }

    @ViewBuilder private var handwriting: some View {
        if let image = UIImage(data: draft.handwriting) {
            Image(uiImage: image).resizable().scaledToFit().padding(24).accessibilityLabel("내 필기")
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(connecting == nil
                ? "필기와 같은지 비교하세요. 잘못 읽은 원자나 결합은 터치해서 고칩니다."
                : "이을 원자를 터치하세요.")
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

    private var editor: some View {
        let size = structure.size(fontSize: fontSize)
        let points = structure.points(fontSize: fontSize)
        let picture = UIGraphicsImageRenderer(size: size).image { _ in
            structure.draw(in: CGRect(origin: .zero, size: size), fontSize: fontSize, marksErrors: true)
        }
        return ZStack(alignment: .topLeading) {
            Image(uiImage: picture).accessibilityHidden(true)
            if connecting == nil {
                ForEach(structure.bonds.indices, id: \.self) { index in
                    bondMenu(index).position(middle(of: structure.bonds[index], points))
                }
            }
            ForEach(structure.atoms.indices, id: \.self) { index in
                atomButton(index).position(points[index])
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func middle(of bond: Structure.Bond, _ points: [CGPoint]) -> CGPoint {
        let (a, b) = (points[bond.from], points[bond.to])
        return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }

    private func change(_ name: String, _ index: Int, _ value: Any = 0) {
        if let changed = Chemistry.change(structure, name, index, value) { steps.append(changed) }
    }

    private func target(_ size: CGFloat, isMarked: Bool = false) -> some View {
        Circle().fill(isMarked ? Color.blue.opacity(0.3) : Color.clear).frame(width: size, height: size).contentShape(Circle())
    }

    @ViewBuilder private func atomButton(_ index: Int) -> some View {
        let name = "원자 \(index + 1), \(structure.atoms[index].label)"
        if let start = connecting {
            Button {
                if start != index { change("connect", start, index) }
                connecting = nil
            } label: { target(44, isMarked: start == index) }
                .accessibilityLabel(name)
        } else {
            Menu {
                Menu("원소 바꾸기") {
                    ForEach(symbols, id: \.self) { symbol in Button(symbol) { change("element", index, symbol) } }
                }
                groupMenu("묶음으로 바꾸기", "replace", index)
                groupMenu("묶음 붙이기", "attach", index)
                Button("전하 +1") { change("charge", index, 1) }
                Button("전하 −1") { change("charge", index, -1) }
                Button("다른 원자와 잇기") { connecting = index }
                Button("원자 삭제", role: .destructive) { change("removeAtom", index) }
            } label: { target(36) }
                .accessibilityLabel(name)
        }
    }

    private func groupMenu(_ title: String, _ name: String, _ index: Int) -> some View {
        Menu(title) {
            ForEach(groups, id: \.0) { group in Button(group.0) { change(name, index, group.1) } }
        }
    }

    private func bondMenu(_ index: Int) -> some View {
        Menu {
            Button("단일 결합") { change("order", index, 1) }
            Button("이중 결합") { change("order", index, 2) }
            Button("삼중 결합") { change("order", index, 3) }
            Button("결합 삭제", role: .destructive) { change("removeBond", index) }
        } label: { target(28) }
            .accessibilityLabel("결합 \(index + 1), \(structure.bonds[index].order)중")
    }
}
