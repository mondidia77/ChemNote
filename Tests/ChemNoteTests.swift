import CryptoKit
import PDFKit
import PencilKit
import SwiftUI
import XCTest
@testable import ChemNote

@MainActor
final class ChemNoteTests: XCTestCase {
    /// The canvas does not draw strokes again that only got another transform.
    func testShowsMovedInkInItsNewPlace() throws {
        let scene = try XCTUnwrap(waitFor { UIApplication.shared.connectedScenes.first as? UIWindowScene })
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        window.rootViewController = UIViewController()
        let canvas = PKCanvasView(frame: CGRect(x: 0, y: 0, width: 600, height: 600))
        canvas.overrideUserInterfaceStyle = .light
        canvas.backgroundColor = .white
        window.rootViewController?.view.addSubview(canvas)
        window.makeKeyAndVisible()
        func dark(_ y: CGFloat) -> Int {
            let area = CGRect(x: 150, y: y - 20, width: 100, height: 40)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: area.size, format: format).image { context in
                context.cgContext.translateBy(x: -area.minX, y: -area.minY)
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
            }
            var bytes = [UInt8](repeating: 0, count: 100 * 40 * 4)
            CGContext(data: &bytes, width: 100, height: 40, bitsPerComponent: 8, bytesPerRow: 400, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(image.cgImage!, in: CGRect(x: 0, y: 0, width: 100, height: 40))
            return stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0 + 3] > 200 && bytes[$0] < 100 }.count
        }
        let line = CleanShape(points: [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100)])
        canvas.drawing = PKDrawing(strokes: [line.stroke(with: PKInkingTool(.monoline, color: .black, width: 6))])
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        XCTAssertGreaterThan(dark(100), 500)
        canvas.drawing = canvas.drawing.moved(by: CGAffineTransform(translationX: 0, y: 200))
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(dark(100), 0)
        XCTAssertGreaterThan(dark(300), 500)
    }

    func testReadsTheAnswerOfEveryProvider() throws {
        let claude = #"{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":""},{"type":"text","text":"{\"lines\":[\"H₂SO₄\"]}"}]}"#
        let gemini = #"{"status":"completed","steps":[{"type":"thought","signature":"x"},{"type":"model_output","content":[{"type":"text","text":"{\"lines\":[\"H₂SO₄\"]}"}]}]}"#
        let openAI = #"{"status":"completed","output":[{"type":"reasoning","summary":[]},{"type":"message","content":[{"type":"output_text","text":"{\"lines\":[\"H₂SO₄\"]}"}]}]}"#
        XCTAssertEqual(try parseLines(Data(claude.utf8), from: .claude), ["H₂SO₄"])
        XCTAssertEqual(try parseLines(Data(gemini.utf8), from: .gemini), ["H₂SO₄"])
        XCTAssertEqual(try parseLines(Data(openAI.utf8), from: .openAI), ["H₂SO₄"])
    }

    func testWarnsAboutFormulasThatCannotBeRight() {
        for right in [
            "2H₂ + O₂ → 2H₂O", "2H₂(g) + O₂ (g) → 2H₂O(l)", "CuSO₄·5H₂O → CuSO₄ + 5H₂O", "K₄[Fe(CN)₆]", "Zn → Zn²⁺ + 2e⁻",
            "Ag⁺(aq) + Cl⁻(aq) → AgCl(s)↓", "N₂ + 3H₂ ⇌ 2NH₃", "CaCO₃ →[열] CaO + CO₂", "2KClO₃ →[Δ, MnO₂] 2KCl + 3O₂",
            "MnO₄⁻ + 5Fe²⁺ + 8H⁺ → Mn²⁺ + 5Fe³⁺ + 4H₂O", "Fe²⁺ + 6CN⁻ → [Fe(CN)₆]⁴⁻", "H₂ + ½O₂ → H₂O", "H₂ + 1/2 O₂ → H₂O",
            "H₂ + 0.5O₂ -> H₂O", "2H2+O2->2H2O", "CH₂=CH₂ + H₂ → CH₃-CH₃", "오늘은 산화 환원을 배웠다", "Oxidation is loss.", "¹⁴CO₂", ""
        ] {
            XCTAssertEqual(formulaWarnings(right), [], right)
        }
        XCTAssertEqual(formulaWarnings("H₂ + O₂ → H₂O"), ["양쪽 원자 수가 다릅니다: O"])
        XCTAssertEqual(formulaWarnings("Fe²⁺ → Fe³⁺"), ["양쪽 전하의 합이 다릅니다."])
        XCTAssertEqual(formulaWarnings("Cu + Ag⁺ → Cu²⁺ + 2Ag"), ["양쪽 원자 수가 다릅니다: Ag", "양쪽 전하의 합이 다릅니다."])
        XCTAssertEqual(formulaWarnings("Xx₂O"), ["없는 원소 기호: Xx"])
        XCTAssertEqual(formulaWarnings("산화\nH₂ → 2H₂"), ["2번째 줄: 양쪽 원자 수가 다릅니다: H"])
        // Must not look as if it were right.
        for unreadable in ["수소 + 산소 → 물", "H₂ + → H₂O", "Ca(OH₂ → CaO", "²³⁸U → ²³⁴Th + ⁴He", "1/0H₂ → H₂"] {
            XCTAssertEqual(formulaWarnings(unreadable), ["읽을 수 없는 부분이 있어 식을 검사하지 못했습니다."], unreadable)
        }
    }

    func testReadsChecksAndChangesStructures() throws {
        // The structures that were drawn by hand for the accuracy check, as they were read.
        for (smiles, atoms) in [
            ("OC1=CC=CC=C1", 7), ("CN1C(=O)N(C)C2=C(C1=O)N(C)C=N2", 14), ("CN(C)CC1=CC=CC=C1", 10),
            ("ClC1=CC(CN)=CC=C1", 9), ("OC1=C(O)C=CC(CCN)=C1", 11)
        ] {
            let structure = try XCTUnwrap(Chemistry.read(smiles), smiles)
            XCTAssertEqual(structure.atoms.count, atoms)
            XCTAssertEqual(structure.warnings, [])
            let size = structure.size(fontSize: 32)
            let shot = XCTAttachment(image: UIGraphicsImageRenderer(size: size).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                structure.draw(in: CGRect(origin: .zero, size: size), fontSize: 32)
            })
            shot.name = "s0 \(atoms) atoms"
            shot.lifetime = .keepAlways
            add(shot)
        }
        XCTAssertEqual(Chemistry.read("[NH4+]")?.warnings, [])
        XCTAssertEqual(Chemistry.read("CC(C)(C)(C)C")?.warnings, ["C 원자의 결합이 5개로 너무 많습니다."])
        for wrong in ["", "garbage(", "C1CC", "*c1ccccc1"] { XCTAssertNil(Chemistry.read(wrong), wrong) }

        let phenol = try XCTUnwrap(Chemistry.read("Oc1ccccc1"))
        XCTAssertEqual(Chemistry.change(phenol, "element", 0, "N")?.atoms[0].hydrogens, 2)
        XCTAssertEqual(Chemistry.change(phenol, "charge", 0, -1)?.atoms[0].charge, -1)
        // Drawn from an atom to the right, without moving the others.
        let longer = try XCTUnwrap(Chemistry.change(phenol, "attach", 4, ["group": "C", "element": "Cl", "angle": 0] as [String: Any]))
        XCTAssertEqual(longer.atoms.last?.label, "Cl")
        XCTAssertEqual(longer.atoms[7].x - longer.atoms[4].x, 1, accuracy: 0.01)
        XCTAssertEqual(longer.atoms[1].x - longer.atoms[0].x, phenol.atoms[1].x - phenol.atoms[0].x, accuracy: 0.01)
        // Replaces OH, but is added to an atom of the ring. No warning about the N.
        for (atom, count) in [(0, 9), (4, 10)] {
            let nitro = try XCTUnwrap(Chemistry.change(phenol, "group", atom, "[N+](=O)[O-]"))
            XCTAssertEqual(nitro.atoms.count, count)
            XCTAssertEqual(nitro.warnings, [])
        }
        XCTAssertEqual(Chemistry.change(phenol, "removeAtom", 0)?.atoms.count, 6)
        XCTAssertEqual(Chemistry.change(phenol, "removeBond", 0)?.bonds.count, 6)
        XCTAssertEqual(Chemistry.change(phenol, "connect", 0, 3)?.bonds.count, 8)
        XCTAssertEqual(Chemistry.change(phenol, "nextOrder", 0)?.warnings.count, 1)
        XCTAssertEqual(Chemistry.change(phenol, "clean", 0)?.atoms.count, 7)
        XCTAssertNil(Chemistry.change(try XCTUnwrap(Chemistry.read("O")), "removeAtom", 0))

        // Erased together, also with the bonds of what is gone.
        let erased = try XCTUnwrap(Chemistry.change(phenol, "erase", 0, ["atoms": [0, 3], "bonds": [5]]))
        XCTAssertEqual(erased.atoms.count, 5)
        XCTAssertNil(Chemistry.change(phenol, "erase", 0, ["atoms": Array(0..<7), "bonds": []]))

        // Turned to the right. The letters stay upright, and hydrogens go where no bond is.
        for smiles in ["Oc1ccccc1", "CNC", "C[C@H](O)CC", "NC(=O)c1ccc[nH]1"] {
            var turned = try XCTUnwrap(Chemistry.read(smiles))
            for step in 1...8 {
                let before = turned
                turned = try XCTUnwrap(Chemistry.change(before, "turn", 0, 45))
                XCTAssertEqual(turned.smiles, before.smiles)
                let (x, y) = (before.atoms[1].x - before.atoms[0].x, before.atoms[1].y - before.atoms[0].y)
                XCTAssertEqual(turned.atoms[1].x - turned.atoms[0].x, (x - y) * 0.7071, accuracy: 0.01)
                XCTAssertEqual(turned.atoms[1].y - turned.atoms[0].y, (x + y) * 0.7071, accuracy: 0.01)
                // Drawn anew it stays turned.
                let clean = try XCTUnwrap(Chemistry.change(turned, "clean", 0))
                let kept = (clean.atoms[1].x - clean.atoms[0].x) * (turned.atoms[1].x - turned.atoms[0].x)
                    + (clean.atoms[1].y - clean.atoms[0].y) * (turned.atoms[1].y - turned.atoms[0].y)
                XCTAssertGreaterThan(kept, 0.99, "\(smiles) \(step)")
                let size = turned.size(fontSize: 32)
                let shot = XCTAttachment(image: UIGraphicsImageRenderer(size: size).image { context in
                    UIColor.white.setFill()
                    context.fill(CGRect(origin: .zero, size: size))
                    turned.draw(in: CGRect(origin: .zero, size: size), fontSize: 32)
                })
                shot.name = "s5 turned \(smiles.filter(\.isLetter)) \(step)"
                shot.lifetime = .keepAlways
                add(shot)
            }
        }
        // By any angle, and drawn anew it keeps that too.
        let free = try XCTUnwrap(Chemistry.change(phenol, "turn", 0, 20.0))
        let shown = phenol.turned(by: 20 * .pi / 180)
        for structure in [shown, try XCTUnwrap(Chemistry.change(free, "clean", 0))] {
            for (one, other) in zip(structure.atoms, free.atoms) {
                XCTAssertEqual(one.x - structure.atoms[0].x, other.x - free.atoms[0].x, accuracy: 0.02)
                XCTAssertEqual(one.y - structure.atoms[0].y, other.y - free.atoms[0].y, accuracy: 0.02)
            }
        }
        var placed = Formula(text: "", ink: PKDrawing(), origin: CGPoint(x: 300, y: 300), fontSize: 20, structure: phenol)
        let old = try XCTUnwrap(placed.layout?.frame)
        placed.turn(to: free, on: notePageSize)
        XCTAssertEqual(try XCTUnwrap(placed.layout?.frame.midX), old.midX, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(placed.layout?.frame.midY), old.midY, accuracy: 0.1)

        func amine(_ ends: [(CGFloat, CGFloat)]) -> Structure {
            let places = [(CGFloat(0), CGFloat(0))] + ends
            return Structure(
                atoms: places.enumerated().map {
                    .init(x: $1.0, y: $1.1, label: $0 == 0 ? "N" : "C", charge: 0, hydrogens: 1, bonds: 1, hasTooManyBonds: false)
                },
                bonds: ends.indices.map { .init(from: 0, to: $0 + 1, order: 1, side: 0, wedge: 0) }, smiles: "", molfile: "")
        }
        XCTAssertEqual(amine([(-0.87, 0.5)]).hydrogenSide(of: 0), .right)
        XCTAssertEqual(amine([(0.87, 0.5)]).hydrogenSide(of: 0), .left)
        XCTAssertEqual(amine([(0.87, 0.5), (-0.87, 0.5)]).hydrogenSide(of: 0), .above)
        XCTAssertEqual(amine([(0.87, -0.5), (-0.87, -0.5)]).hydrogenSide(of: 0), .below)
        XCTAssertEqual(amine([(0.87, -0.5), (-0.87, -0.5), (0, 1)]).hydrogenSide(of: 0), .above)
        XCTAssertEqual(amine([(0.87, 0.5), (-0.87, 0.5)]).points(fontSize: 10)[0].y, 18, accuracy: 0.01)

        // The double bond that both rings of caffeine share: its second line goes to the other ring, stays there, then it is single.
        let caffeine = try XCTUnwrap(Chemistry.read("CN1C(=O)N(C)C2=C(C1=O)N(C)C=N2"))
        let rings = Chemistry.rings(of: caffeine)
        let shared = try XCTUnwrap(caffeine.bonds.firstIndex { bond in rings.allSatisfy { $0.contains(bond.from) && $0.contains(bond.to) } })
        func ringWithLine(_ structure: Structure) -> Int? {
            let bond = structure.bonds[shared], (a, b) = (structure.atoms[bond.from], structure.atoms[bond.to])
            return Chemistry.rings(of: structure).first { ring in
                let x = ring.reduce(0) { $0 + structure.atoms[$1].x } / CGFloat(ring.count) - a.x
                let y = ring.reduce(0) { $0 + structure.atoms[$1].y } / CGFloat(ring.count) - a.y
                return ((b.x - a.x) * y - (b.y - a.y) * x) * bond.side > 0
            }?.count
        }
        let other = try XCTUnwrap(Chemistry.change(caffeine, "nextOrder", shared))
        XCTAssertEqual(other.bonds[shared].order, 2)
        XCTAssertEqual(other.smiles, caffeine.smiles)
        XCTAssertEqual(try XCTUnwrap(ringWithLine(caffeine)) + (try XCTUnwrap(ringWithLine(other))), 11)
        for name in ["turn", "clean", "charge"] {
            XCTAssertEqual(try ringWithLine(XCTUnwrap(Chemistry.change(other, name, 0, 1))), ringWithLine(other), name)
            XCTAssertEqual(try ringWithLine(XCTUnwrap(Chemistry.change(caffeine, name, 0, 1))), ringWithLine(caffeine), name)
        }
        XCTAssertEqual(Chemistry.change(other, "nextOrder", shared)?.bonds[shared].order, 1)

        // Cyclopentane becomes cyclohexane. Groups and other rings stay, and what they need cannot be taken away.
        for (smiles, ring, size, result) in [
            ("C1CCCC1", 0, 6, "C1CCCCC1"), ("CC1CCCCC1", 0, 5, "CC1CCCC1"), ("c1ccccc1", 0, 5, "C1C=CC=C1"),
            ("CC1(C)CC1", 0, 7, "CC1(C)CCCCCC1"), ("C1CCC2CCCCC2C1", 0, 5, "C1CC2CCCCC2C1")
        ] {
            let start = try XCTUnwrap(Chemistry.read(smiles))
            let resized = try XCTUnwrap(Chemistry.change(start, "ring", ring, size), smiles)
            XCTAssertEqual(Chemistry.read(resized.smiles)?.smiles, Chemistry.read(result)?.smiles)
            XCTAssertEqual(resized.warnings, [])
            XCTAssertTrue(Chemistry.rings(of: resized).contains { $0.count == size })
        }
        XCTAssertNil(Chemistry.change(try XCTUnwrap(Chemistry.read("CN1C(=O)N(C)C(=O)C1=O")), "ring", 0, 3))

        // Kept with the note, resized like a text, and not found as words.
        var formula = Formula(text: phenol.smiles, ink: PKDrawing(), origin: CGPoint(x: 50, y: 50), fontSize: 20)
        formula.structure = phenol
        let note = Note(formulas: [try JSONDecoder().decode(Formula.self, from: JSONEncoder().encode(formula))])
        XCTAssertEqual(note.formulas[0].structure, phenol)
        XCTAssertEqual(formula.copy?.structure, phenol)
        XCTAssertEqual(try note.find("cc"), [])
        let before = try XCTUnwrap(formula.layout).frame
        formula.scaleText(by: 2)
        XCTAssertEqual(try XCTUnwrap(formula.layout).frame.width, before.width * 2, accuracy: 0.1)
    }

    func testStartsAStructureWithOneLine() throws {
        func walk(_ corners: [CGPoint]) -> [CGPoint] {
            zip(corners, corners.dropFirst()).flatMap { a, b in
                (0..<20).map { CGPoint(x: a.x + (b.x - a.x) * CGFloat($0) / 20, y: a.y + (b.y - a.y) * CGFloat($0) / 20 + CGFloat($0 % 2)) }
            } + corners.suffix(1)
        }
        func ring(_ count: Int) -> [CGPoint] {
            (0...count).map { index in
                let angle = CGFloat(index % count) * 2 * .pi / CGFloat(count)
                return CGPoint(x: 200 + 80 * cos(angle), y: 200 + 80 * sin(angle))
            }
        }
        for (line, smiles) in [
            ([CGPoint(x: 0, y: 0), CGPoint(x: 90, y: 10)], "CC"), ([CGPoint(x: 0, y: 0), CGPoint(x: 15, y: 5)], "CC"),
            ((0...5).map { CGPoint(x: 60 * CGFloat($0), y: $0 % 2 == 0 ? 0 : 35) }, "CCCCCC"),
            (ring(6), "C1CCCCC1"), (ring(5), "C1CCCC1"), (ring(3), "C1CC1")
        ] {
            XCTAssertEqual(Chemistry.read(walk(line))?.smiles, Chemistry.read(smiles)?.smiles, smiles)
        }
        XCTAssertEqual(Chemistry.read(ring(40))?.smiles, Chemistry.read("C1CCCCC1")?.smiles)
        XCTAssertNil(Chemistry.read([CGPoint]()))
        XCTAssertNil(Chemistry.change(.empty, "clean", 0))
        XCTAssertEqual(Chemistry.rings(of: .empty), [])
    }

    func testErasesAsWideAsChosen() throws {
        var tools = ToolSettings()
        tools.kind = .eraser
        tools.erasesStrokes = false
        for width in [ToolSettings.eraserRange.lowerBound, 37, ToolSettings.eraserRange.upperBound] {
            tools.points = width
            XCTAssertEqual(try XCTUnwrap(tools.tool as? PKEraserTool).width, width, accuracy: 0.1)
        }
        XCTAssertEqual(tools.penWidths, ToolSettings().penWidths)

        let line = CleanShape(points: [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100)]).stroke(with: PKInkingTool(.pen, color: .black, width: 4))
        func isTouched(_ y: CGFloat, _ radius: CGFloat) -> Bool {
            line.isTouched(from: CGPoint(x: 150, y: y), to: CGPoint(x: 250, y: y), within: radius, in: line.renderBounds)
        }
        XCTAssertTrue(isTouched(130, 30))
        XCTAssertFalse(isTouched(130, 20))
        // Fast across it, without a point on the line.
        XCTAssertTrue(line.isTouched(from: CGPoint(x: 200, y: 50), to: CGPoint(x: 205, y: 150), within: 2, in: line.renderBounds))
    }

    func testReadsLabelsWrittenOnAtoms() throws {
        for (text, name, value) in [
            ("N N", "element", "N"), ("0 O", "element", "O"), ("Si SI", "element", "Si"), ("NH NH", "element", "N"), ("cl CI", "group", "Cl"),
            ("CH, CH3", "group", "C"), ("NH2 NH,", "group", "N"), ("OCH, OCH3", "group", "OC"), ("N02 NO", "group", "[N+](=O)[O-]"),
            ("C2H5 C2H5", "group", "CC"), ("C6H5 C6H5", "group", "c1ccccc1"), ("COOH CO0H", "group", "C(=O)O")
        ] {
            let change = try XCTUnwrap(AtomLabel.change(for: text), text)
            XCTAssertEqual([change.name, change.value], [name, value], text)
        }
        for wrong in ["", "N", "N O", "XX", "hello hello"] { XCTAssertNil(AtomLabel.change(for: wrong), wrong) }

        func line(_ points: (CGFloat, CGFloat)...) -> [CGPoint] { points.map { CGPoint(x: $0.0, y: $0.1) } }
        func circle(_ x: CGFloat) -> [CGPoint] {
            (0...16).map { CGPoint(x: x + 18 * cos(CGFloat($0) * .pi / 8), y: 28 + 28 * sin(CGFloat($0) * .pi / 8)) }
        }
        let h = [line((50, 0), (50, 56)), line((84, 0), (84, 56)), line((50, 28), (84, 28))]
        for (strokes, value) in [
            ([line((0, 56), (0, 0), (36, 56), (36, 0))], "N"), ([circle(18)], "O"), ([circle(18)] + h, "O"),
            ([line((0, 0), (0, 56)), line((0, 0), (32, 0)), line((0, 26), (24, 26))], "F")
        ] {
            XCTAssertEqual(AtomLabel.change(for: strokes)?.value, value)
        }
    }

    func testTellsScribblesFromLetters() {
        func line(_ corners: [(CGFloat, CGFloat)]) -> [CGPoint] {
            zip(corners, corners.dropFirst()).flatMap { a, b in
                (0..<10).map { step in
                    let part = CGFloat(step) / 10
                    return CGPoint(x: a.0 + part * (b.0 - a.0), y: a.1 + part * (b.1 - a.1) + (step % 2 == 0 ? 1 : 0))
                }
            }
        }
        XCTAssertTrue(isScribble(line([(0, 0), (40, 5), (0, 10), (40, 15), (0, 20), (40, 25)])))
        XCTAssertTrue(isScribble(line([(0, 30), (8, 0), (16, 30), (24, 0), (32, 30), (40, 0)])))
        let letters: [[(CGFloat, CGFloat)]] = [
            [(0, 0), (0, 40)], [(0, 40), (0, 0), (25, 40), (25, 0)], [(0, 0), (10, 40), (20, 0), (30, 40), (40, 0)],
            [(0, 0), (25, 8), (8, 20), (25, 32), (0, 40)], [(25, 0), (0, 10), (25, 30), (0, 40)],
            [(0, 40), (0, 0), (25, 10), (0, 20), (25, 30), (0, 40)]
        ]
        for letter in letters { XCTAssertFalse(isScribble(line(letter))) }
    }

    func testReadsStructureAnswers() throws {
        // Caffeine as it was drawn on the iPad, where it had been read as another molecule with the same atoms.
        let drawn: [(String, Double, Double)] = [
            ("N", 340, 680), ("C", 410, 550), ("O", 395, 450), ("C", 540, 645), ("C", 540, 760), ("N", 450, 830), ("C", 350, 790),
            ("O", 247, 893), ("C", 255, 540), ("C", 442, 1040), ("N", 645, 580), ("C", 775, 645), ("N", 660, 785), ("C", 750, 460)
        ]
        let lines = [
            (1, 2, 1), (2, 3, 2), (2, 4, 1), (4, 5, 2), (5, 6, 1), (6, 7, 1), (7, 1, 1), (7, 8, 2), (1, 9, 1), (6, 10, 1), (4, 11, 1),
            (11, 12, 1), (12, 13, 2), (13, 5, 1), (11, 14, 1)
        ]
        let atoms = drawn.enumerated().map { StructureReading.Atom(id: $0 + 1, element: $1.0, charge: 0, x: $1.1, y: $1.2) }
        let bonds = lines.map { StructureReading.Bond(from: $0.0, to: $0.1, order: $0.2, wedge: 0) }
        let text = String(decoding: try JSONEncoder().encode(StructureReading(atoms: atoms, bonds: bonds, uncertain: ["O"])), as: UTF8.self)
        let answer = try JSONSerialization.data(withJSONObject: [
            "stop_reason": "end_turn", "content": [["type": "text", "text": text]]
        ] as [String: Any])
        let reading: StructureReading = try parseAnswer(answer, from: .claude)
        XCTAssertEqual(reading.uncertain, ["O"])
        let caffeine = try XCTUnwrap(Chemistry.read(reading))
        XCTAssertEqual(caffeine.bonds.map { [$0.from + 1, $0.to + 1, $0.order] }, lines.map { [$0.0, $0.1, $0.2] })
        XCTAssertEqual(caffeine.warnings, [])
        // Turned like the handwriting: the first methyl to the left of the other one, the lower O below the upper one.
        XCTAssertLessThan(caffeine.atoms[8].x, caffeine.atoms[13].x)
        XCTAssertGreaterThan(caffeine.atoms[7].y, caffeine.atoms[2].y)
        let size = caffeine.size(fontSize: 32)
        let shot = XCTAttachment(image: UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            caffeine.draw(in: CGRect(origin: .zero, size: size), fontSize: 32)
        })
        shot.name = "s0 drawn caffeine"
        shot.lifetime = .keepAlways
        add(shot)

        // The second reading on the iPad made one atom of the two that both rings share. Such a reading keeps its places,
        // so that the missing atom can be put where it was drawn.
        let merged = StructureReading(
            atoms: atoms.filter { $0.id != 5 },
            bonds: bonds.filter { !($0.from == 4 && $0.to == 5) }.map {
                .init(from: $0.from == 5 ? 4 : $0.from, to: $0.to == 5 ? 4 : $0.to, order: [[11, 12]: 2, [12, 13]: 1, [13, 5]: 2][[$0.from, $0.to]] ?? $0.order, wedge: 0)
            }, uncertain: [])
        var repaired = try XCTUnwrap(Chemistry.read(merged))
        XCTAssertEqual(repaired.warnings, ["C 원자의 결합이 5개로 너무 많습니다.", "N 원자의 결합이 4개로 너무 많습니다."])
        XCTAssertGreaterThan(repaired.atoms[12].x, repaired.atoms[3].x)
        func bond(_ a: Int, _ b: Int) throws -> Int {
            try XCTUnwrap(repaired.bonds.firstIndex { Set([$0.from, $0.to]) == [a, b] })
        }
        repaired = try XCTUnwrap(Chemistry.change(repaired, "removeBond", bond(3, 4)))
        repaired = try XCTUnwrap(Chemistry.change(repaired, "removeBond", bond(3, 11)))
        repaired = try XCTUnwrap(Chemistry.change(repaired, "attach", 3, ["group": "C", "angle": Double.pi / 2] as [String: Any]))
        repaired = try XCTUnwrap(Chemistry.change(repaired, "connect", 13, 4))
        repaired = try XCTUnwrap(Chemistry.change(repaired, "connect", 13, 11))
        for (a, b) in [(3, 13), (9, 10), (9, 10), (10, 11)] {
            repaired = try XCTUnwrap(Chemistry.change(repaired, "nextOrder", bond(a, b)))
        }
        XCTAssertEqual(repaired.warnings, [])
        XCTAssertEqual(Chemistry.read(repaired.smiles)?.smiles, Chemistry.read(caffeine.smiles)?.smiles)

        // Nothing is guessed from an empty list, a missing atom or a placeholder.
        XCTAssertNil(Chemistry.read(StructureReading(atoms: [], bonds: [], uncertain: [])))
        XCTAssertNil(Chemistry.read(StructureReading(atoms: atoms, bonds: [.init(from: 1, to: 99, order: 1, wedge: 0)], uncertain: [])))
        XCTAssertNil(Chemistry.read(StructureReading(atoms: [.init(id: 1, element: "R", charge: 0, x: 0, y: 0)], bonds: [], uncertain: [])))
    }

    func testReportsRefusalsAndServerErrors() {
        XCTAssertThrowsError(try parseLines(Data(#"{"stop_reason":"refusal","content":[]}"#.utf8), from: .claude))
        XCTAssertEqual(serverMessage(Data(#"{"error":{"message":"bad key"}}"#.utf8)), "bad key")
        XCTAssertEqual(serverMessage(Data(#"[{"error":{"code":400,"message":"bad key"}}]"#.utf8)), "bad key")
    }

    func testTriesOtherModelsOnlyWhileTheServerIsBusy() async throws {
        var asked: [String] = []
        let answer = try await firstAnswer(from: .gemini, firstDelay: 0) { model in
            asked.append(model)
            return model == "gemini-3.8-flash" ? (Data("ok".utf8), 200) : (Data(), 503)
        }
        XCTAssertEqual(answer, Data("ok".utf8))
        XCTAssertEqual(asked, ["gemini-helium", "gemini-helium", "gemini-3.8-flash"])

        for (status, attempts) in [(503, 4), (403, 1)] {
            asked = []
            do {
                _ = try await firstAnswer(from: .gemini, firstDelay: 0) { model in
                    asked.append(model)
                    return (Data(#"{"error":{"message":"no"}}"#.utf8), status)
                }
                XCTFail("must throw")
            } catch {
                XCTAssertEqual(error.localizedDescription, "Gemini 오류 \(status): no")
            }
            XCTAssertEqual(asked.count, attempts)
        }
    }

    func testReplacedTextMovesResizesAndRestoresTheInk() throws {
        var note = sampleNote()
        let id = note.formulas[0].id
        note.placeText(id)
        XCTAssertEqual(note.drawing.strokes.count, 1)
        XCTAssertEqual(note.formulas[0].ink?.strokes.count, 1)

        let before = try XCTUnwrap(note.formulas[0].layout)
        note.formulas[0].scaleText(by: 2)
        note.formulas[0].moveText(by: CGSize(width: 30, height: -9999), on: note.size)
        let after = try XCTUnwrap(note.formulas[0].layout)
        XCTAssertEqual(after.fontSize, before.fontSize * 2, accuracy: 0.01)
        XCTAssertEqual(after.frame.origin, CGPoint(x: 30, y: 0))

        note.formulas[0].fontName = "Courier-Bold"
        note = try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(note))
        XCTAssertEqual(note.formulas[0].font(size: 20).fontName, "Courier-Bold")
        XCTAssertNotEqual(note.formulas[0].layout?.frame.width, after.frame.width)
        note.formulas[0].fontName = "No such font"
        XCTAssertEqual(note.formulas[0].font(size: 20), .systemFont(ofSize: 20))

        note.restoreInk(id)
        XCTAssertEqual(note.drawing.strokes.count, 2)
        XCTAssertNil(note.formulas[0].layout)
    }

    func testOpensNotesSavedBeforeReplacingExisted() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","text":"H₂O"}"#
        XCTAssertNil(try JSONDecoder().decode(Formula.self, from: Data(old.utf8)).area)
    }

    func testRendersTheSelectedArea() throws {
        let png = sampleNote().drawing.png(of: CGRect(x: 0, y: 0, width: 100, height: 50))
        let image = try XCTUnwrap(UIImage(data: png))
        XCTAssertEqual(image.size, CGSize(width: 1600, height: 800))
    }

    /// Puts the real editor on screen, which creates the canvas and the tool picker.
    func testEditorShowsReplacedText() throws {
        var note = sampleNote()
        note.placeText(note.formulas[0].id)
        let scene = try XCTUnwrap(waitFor { UIApplication.shared.connectedScenes.first as? UIWindowScene })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: NavigationStack { NoteEditor(note: .constant(note)) })
        window.makeKeyAndVisible()

        let canvas = try XCTUnwrap(waitFor { self.find(PKCanvasView.self, in: window) })
        XCTAssertEqual(canvas.drawing.strokes.count, 1)
        XCTAssertNotNil(waitFor { self.find(TextLayer.self, in: canvas)?.subviews.first { ($0 as? UILabel)?.text == "H₂O" } })
    }

    func testImportsAPDFAndDeletesItWithItsNote() throws {
        let file = URL.temporaryDirectory.appending(path: "Two pages.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 700, height: 1000)).writePDF(to: file) {
            $0.beginPage()
            $0.beginPage()
        }
        let store = NoteStore()
        let id = try XCTUnwrap(store.importPDF(file))
        let note = try XCTUnwrap(NoteStore().notes.first { $0.id == id })
        XCTAssertEqual(note.title, "Two pages")
        XCTAssertEqual(note.size, CGSize(width: 1400, height: 4016))
        store.delete(note)
        XCTAssertFalse(FileManager.default.fileExists(atPath: note.pdfURL.path))

        try Data("not a PDF".utf8).write(to: file)
        XCTAssertNil(store.importPDF(file))
        XCTAssertNotNil(store.error)
    }

    func testEveryToolCanBeBuiltAndIsRemembered() throws {
        var settings = ToolSettings()
        for kind in ToolSettings.Kind.allCases {
            settings.kind = kind
            for width in 0..<3 {
                settings.width = width
                _ = settings.tool
            }
        }
        settings.kind = .pen
        settings.width = 1
        settings.points = 9
        XCTAssertEqual((settings.tool as? PKInkingTool)?.width ?? 0, 9, accuracy: 0.01)
        settings.kind = .highlighter
        settings.color = Color(hex: 0x12AB9F).hex
        XCTAssertEqual(settings.color, 0x12AB9F)
        XCTAssertEqual(settings.penColor, 0)
        XCTAssertEqual(try JSONDecoder().decode(ToolSettings.self, from: JSONEncoder().encode(settings)), settings)
    }

    func testPencilWritingOnTheEmptyPageStartsAText() throws {
        let old = ToolSettings.load()
        defer { old.save() }
        var tools = ToolSettings()
        tools.kind = .text
        tools.save()
        let store = NoteStore()
        let id = store.add()
        let note = try XCTUnwrap(store.notes.first { $0.id == id })
        defer { store.delete(note) }
        let scene = try XCTUnwrap(waitFor { UIApplication.shared.connectedScenes.first as? UIWindowScene })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: NavigationStack { NoteEditor(note: store.binding(for: note)) })
        window.makeKeyAndVisible()
        let canvas = try XCTUnwrap(waitFor { self.find(PKCanvasView.self, in: window) })
        let layer = try XCTUnwrap(waitFor { self.find(TextLayer.self, in: canvas) })
        let coordinator = try XCTUnwrap(canvas.delegate as? NoteCanvas.Coordinator)
        let interaction = try XCTUnwrap(layer.interactions.first { $0 is UIIndirectScribbleInteraction<NoteCanvas.Coordinator> })
        XCTAssertFalse(canvas.drawingGestureRecognizer.isEnabled)

        func element(at point: CGPoint) -> UUID? {
            var found: [UUID] = []
            coordinator.indirectScribbleInteraction(
                interaction, requestElementsIn: CGRect(origin: point, size: CGSize(width: 30, height: 20))) { found = $0 }
            return found.first
        }
        func write(_ text: String, at point: CGPoint) throws {
            let target = try XCTUnwrap(element(at: point))
            var input: UITextView?
            coordinator.indirectScribbleInteraction(interaction, focusElementIfNeeded: target, referencePoint: point) {
                input = $0 as? UITextView
            }
            try XCTUnwrap(input).insertText(text)
        }
        func texts() -> [String] { store.notes.first { $0.id == id }?.formulas.map(\.text) ?? [] }
        try write("물", at: CGPoint(x: 100, y: 100))
        // Beside the text that is being written it continues, far away it starts another one.
        try write(" H", at: CGPoint(x: 160, y: 140))
        XCTAssertEqual(texts(), ["물 H"])
        try write("b", at: CGPoint(x: 100, y: 500))
        XCTAssertEqual(texts(), ["물 H", "b"])
        // Deleting everything removes a typed text.
        let input = try XCTUnwrap(find(UITextView.self, in: layer))
        input.deleteBackward()
        input.resignFirstResponder()
        XCTAssertEqual(texts(), ["물 H"])
    }

    func testOnlyAnEmptyLastPageCanBeRemoved() {
        var note = sampleNote()
        XCTAssertEqual(note.size, notePageSize)
        XCTAssertFalse(note.canRemoveLastPage)
        note.pageCount = 1
        XCTAssertEqual(note.size.height, 1980)
        XCTAssertFalse(note.canRemoveLastPage)
        note.pageCount = 2
        XCTAssertEqual(note.size.height, 3976)
        XCTAssertTrue(note.canRemoveLastPage)
        note.formulas.append(Formula(text: "x", ink: PKDrawing(), origin: CGPoint(x: 0, y: 2100), fontSize: 20))
        XCTAssertFalse(note.canRemoveLastPage)
    }

    func testLassoPicksStrokesAndConvertsOnlyThose() throws {
        var note = sampleNote()
        let ring = [CGPoint(x: 20, y: 0), CGPoint(x: 80, y: 0), CGPoint(x: 80, y: 60), CGPoint(x: 20, y: 60), CGPoint(x: 21, y: 2)]
        XCTAssertEqual(note.drawing.strokes(inside: lassoShape(ring, isRectangle: false)), [0])
        XCTAssertEqual(note.drawing.strokes(inside: lassoShape([CGPoint(x: 250, y: 0), CGPoint(x: 350, y: 60)], isRectangle: true)), [1])
        XCTAssertEqual(note.drawing.strokes(inside: lassoShape([CGPoint(x: 100, y: 0), CGPoint(x: 200, y: 60)], isRectangle: true)), [])

        // The second stroke is in the same area but was not picked.
        note.formulas = [Formula(
            text: "x", area: CGRect(x: 0, y: 0, width: 400, height: 50), strokes: [note.drawing.strokes[0].path.creationDate])]
        note = try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(note))
        note.drawing.strokes[1].path = PKStrokePath(
            controlPoints: Array(note.drawing.strokes[1].path), creationDate: Date(timeIntervalSinceNow: 60))
        note.placeText(note.formulas[0].id)
        XCTAssertEqual(note.drawing.strokes.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(note.drawing.strokes.first).renderBounds.minX, 200)
    }

    func testArrangesPagesAndExportsThem() throws {
        var note = sampleNote()
        note.title = "a/b"
        note.paper = .grid
        note.pageCount = 3
        note.placeText(note.formulas[0].id)
        note.arrangePages([1, 2, 0])
        let top = note.pageFrames[2].minY
        XCTAssertEqual(try XCTUnwrap(note.drawing.strokes.first).renderBounds.midY, top + 25, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(note.formulas[0].area).minY, top)
        XCTAssertEqual(try XCTUnwrap(note.formulas[0].ink?.strokes.first).renderBounds.midY, top + 25, accuracy: 1)
        note.arrangePages([0, 0, 1])
        XCTAssertEqual(try XCTUnwrap(note.formulas[0].area).minY, top)

        let file = try note.writePDF()
        XCTAssertEqual(file.lastPathComponent, "a-b.pdf")
        let pdf = try XCTUnwrap(PDFPages(url: file))
        XCTAssertEqual(pdf.frames.count, 3)
        let page = pdf.frames[2]
        let picture = XCTAttachment(image: UIGraphicsImageRenderer(size: CGSize(width: 700, height: 300)).image {
            $0.cgContext.translateBy(x: 0, y: -page.minY)
            pdf.draw(page, in: $0.cgContext)
        })
        picture.name = "x1 exported page"
        picture.lifetime = .keepAlways
        add(picture)
        XCTAssertNotNil(note.thumbnail(of: 2))
        XCTAssertNil(note.thumbnail(of: 3))
    }

    func testArrangesThePagesOfAPDF() throws {
        let file = URL.temporaryDirectory.appending(path: "Mixed.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 700, height: 1000)).writePDF(to: file) {
            $0.beginPage()
            $0.beginPage(withBounds: CGRect(x: 0, y: 0, width: 700, height: 350), pageInfo: [:])
        }
        let store = NoteStore()
        let id = try XCTUnwrap(store.importPDF(file))
        var note = try XCTUnwrap(store.notes.first { $0.id == id })
        defer { store.delete(note) }
        XCTAssertEqual(note.pageFrames.map(\.height), [2000, 700])
        note.arrangePages([1, 0])
        XCTAssertEqual(note.pageFrames.map(\.height), [700, 2000])
        note.arrangePages([1, 0])
        XCTAssertEqual(note.pdfOrder, [0, 1])
    }

    func testBacksUpAndRestoresNotes() async throws {
        FakeDrive.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeDrive.self]
        let backup = Backup(drive: Drive(session: URLSession(configuration: configuration), token: { "token" }))

        let store = NoteStore()
        let folder = Folder(name: "backup")
        store.save(folder)
        let file = URL.temporaryDirectory.appending(path: "backup.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 700, height: 350)).writePDF(to: file) { $0.beginPage() }
        let id = try XCTUnwrap(store.importPDF(file, in: folder.id))
        let kept = store.add()
        let photo = UUID()
        try Data("photo".utf8).write(to: Card.photoURL(photo))
        var note = try XCTUnwrap(store.notes.first { $0.id == id })
        note.cards = [Card(frame: CGRect(x: 0, y: 0, width: 10, height: 10), photo: photo)]
        store.binding(for: note).wrappedValue = note

        await backup.restore(to: store)
        XCTAssertNotNil(backup.error, "there is no backup yet")
        await backup.backUp(store)
        XCTAssertNil(backup.error)
        XCTAssertEqual(FakeDrive.files.values.first { $0.name == "\(photo.uuidString).photo" }?.data, Data("photo".utf8))
        XCTAssertNotNil(FakeDrive.files.values.first { $0.name == "\(id.uuidString).pdf" })
        // Only what changed is sent again, in the place of the old one.
        let (uploads, count) = (FakeDrive.uploads, FakeDrive.files.count)
        store.notes.first { $0.id == kept }.map { store.binding(for: $0).wrappedValue.title = "in the backup" }
        await backup.backUp(store)
        XCTAssertEqual(FakeDrive.files.count, count)
        XCTAssertNotNil(FakeDrive.files.values.first { String(decoding: $0.data, as: UTF8.self).contains("in the backup") })
        XCTAssertLessThan(FakeDrive.uploads - uploads, uploads)

        // As on a new iPad, where one note is newer than its backup.
        let pdf = try Data(contentsOf: note.pdfURL)
        store.delete(note)
        store.delete(folder)
        try FileManager.default.removeItem(at: Card.photoURL(photo))
        store.notes.first { $0.id == kept }.map { store.binding(for: $0).wrappedValue.title = "newer" }
        await backup.restore(to: store)
        XCTAssertNil(backup.error)
        // Read from the disk again.
        let fresh = NoteStore()
        defer { for note in fresh.notes where [id, kept].contains(note.id) { fresh.delete(note) } }
        XCTAssertEqual(fresh.notes.first { $0.id == id }?.cards?.first?.photo, photo)
        XCTAssertEqual(try Data(contentsOf: note.pdfURL), pdf)
        XCTAssertEqual(try Data(contentsOf: Card.photoURL(photo)), Data("photo".utf8))
        XCTAssertEqual(fresh.notes.first { $0.id == kept }?.title, "newer")
        XCTAssertEqual(fresh.notes(in: folder.id).map(\.id), [id])
        fresh.delete(folder)
    }

    func testAddsEmptyPagesInBetween() throws {
        var note = sampleNote()
        note.pageCount = 2
        let old = note.drawing
        note.insertPage(at: 2)
        XCTAssertEqual(note.pageCount, 3)
        XCTAssertEqual(note.drawing, old)
        note.insertPage(at: 0)
        XCTAssertEqual(note.pageFrames.count, 4)
        XCTAssertEqual(try XCTUnwrap(note.drawing.strokes.first).renderBounds.midY, note.pageFrames[1].minY + 25, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(note.formulas[0].area).minY, note.pageFrames[1].minY)
        // Notes from before there were pages stay as they are.
        var long = Note()
        let before = long
        long.insertPage(at: 1)
        XCTAssertEqual(long, before)

        let file = URL.temporaryDirectory.appending(path: "Gaps.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 700, height: 1000)).writePDF(to: file) { context in
            for (word, height) in [("First", 1000), ("Second", 350)] {
                context.beginPage(withBounds: CGRect(x: 0, y: 0, width: 700, height: height), pageInfo: [:])
                (word as NSString).draw(at: CGPoint(x: 100, y: 100), withAttributes: [.font: UIFont.systemFont(ofSize: 40)])
            }
        }
        let store = NoteStore()
        let id = try XCTUnwrap(store.importPDF(file))
        var pdf = try XCTUnwrap(store.notes.first { $0.id == id })
        defer { store.delete(pdf) }
        XCTAssertFalse(pdf.canRemoveLastPage)
        pdf.insertPage(at: 1)
        XCTAssertEqual(pdf.pdfOrder, [0, -1, 1])
        XCTAssertEqual(pdf.pageFrames.map(\.height), [2000, 2000, 700])
        XCTAssertEqual(pdf.pdfSize?.height, pdf.pageFrames.last?.maxY)
        // An empty page keeps its size wherever it goes.
        pdf.insertPage(at: 3)
        pdf.arrangePages([3, 0, 2, 1])
        XCTAssertEqual(pdf.pageFrames.map(\.height), [700, 2000, 700, 2000])
        XCTAssertEqual(pdf.pdfSize?.height, pdf.pageFrames.last?.maxY)
        let content = try XCTUnwrap(ReaderContent(note: pdf))
        XCTAssertEqual((0..<4).map { content.document.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }, ["", "First", "Second", ""])
        let shape = try XCTUnwrap(content.document.page(at: 0)).bounds(for: .cropBox)
        XCTAssertEqual(shape.width / shape.height, 2, accuracy: 0.01)
        XCTAssertEqual(try pdf.find("second").count, 1)
        XCTAssertNil(content.pages.text(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 300)))
        XCTAssertTrue(pdf.canRemoveLastPage)
        pdf.removeLastPage()
        XCTAssertEqual(pdf.pageFrames.map(\.height), [700, 2000, 700])
        XCTAssertEqual(pdf.pdfSize?.height, pdf.pageFrames.last?.maxY)
        XCTAssertFalse(pdf.canRemoveLastPage)
        XCTAssertNotNil(pdf.thumbnail(of: 0))

        // An added page gets its own paper, which goes with it. The pages of the file keep theirs.
        XCTAssertEqual((0..<3).map { pdf.isAdded(page: $0) }, [true, false, false])
        let frames = pdf.pageFrames
        pdf.drawing = PKDrawing(strokes: frames.map { frame in
            let points = [100.0, 300].map { CGPoint(x: $0, y: frame.minY + 300) }
            return CleanShape(points: points).stroke(with: PKInkingTool(.monoline, color: .black, width: 6))
        })
        pdf.setPaper(.grid, color: 0x1C1C1E, page: 1)
        XCTAssertNil(pdf.pageStyles)
        pdf.setPaper(.grid, color: 0x1C1C1E, page: 0)
        XCTAssertEqual(pdf.drawing.strokes.map { Color($0.ink.color).hex }, [0xFFFFFF, 0, 0])
        XCTAssertEqual(pdf.darkAreas.count, 1)
        pdf.arrangePages([1, 0, 2])
        pdf.insertPage(at: 0)
        pdf = try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(pdf))
        XCTAssertEqual((0..<4).map { pdf.style(of: $0) }, [PageStyle(), PageStyle(), PageStyle(paper: .grid, color: 0x1C1C1E), PageStyle()])
        XCTAssertLessThan(try pixel(of: XCTUnwrap(pdf.thumbnail(of: 2)), x: 5, y: 5)[0], 60)
        XCTAssertGreaterThan(try pixel(of: XCTUnwrap(pdf.thumbnail(of: 0)), x: 5, y: 5)[0], 240)
        // Kept, because the document does not keep what draws on its pages.
        let reader = try XCTUnwrap(ReaderContent(note: pdf))
        let read = draw(try XCTUnwrap(reader.document.page(at: 2)), size: CGSize(width: 350, height: 175))
        try withExtendedLifetime(reader) { XCTAssertLessThan(try pixel(of: read, x: 5, y: 5)[0], 60) }
    }

    func testDeletesPagesWithWhatIsOnThem() throws {
        var note = sampleNote()
        note.pageCount = 3
        note.placeText(note.formulas[0].id)
        note.tapes = [Tape(frame: CGRect(x: 0, y: note.pageFrames[2].minY + 10, width: 200, height: 100))]
        XCTAssertFalse(note.isEmpty(page: 0))
        XCTAssertTrue(note.isEmpty(page: 1))
        XCTAssertFalse(note.isEmpty(page: 2))
        note.arrangePages([])
        XCTAssertEqual(note.pageCount, 3)
        // Without the empty page, and the others the other way round.
        note.arrangePages([2, 0])
        XCTAssertEqual(note.pageCount, 2)
        XCTAssertEqual(note.tapes?.map(\.frame.minY), [10])
        XCTAssertEqual(try XCTUnwrap(note.drawing.strokes.first).renderBounds.midY, note.pageFrames[1].minY + 25, accuracy: 1)
        note.arrangePages([0])
        XCTAssertTrue(note.drawing.strokes.isEmpty)
        XCTAssertTrue(note.formulas.isEmpty)
        XCTAssertEqual(note.tapes?.count, 1)

        let file = URL.temporaryDirectory.appending(path: "Deleted.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 700, height: 1000)).writePDF(to: file) { context in
            for (word, height) in [("First", 1000), ("Second", 350), ("Third", 1000)] {
                context.beginPage(withBounds: CGRect(x: 0, y: 0, width: 700, height: height), pageInfo: [:])
                (word as NSString).draw(at: CGPoint(x: 100, y: 100), withAttributes: [.font: UIFont.systemFont(ofSize: 40)])
            }
        }
        let store = NoteStore()
        let id = try XCTUnwrap(store.importPDF(file))
        var pdf = try XCTUnwrap(store.notes.first { $0.id == id })
        defer { store.delete(pdf) }
        pdf.insertPage(at: 0)
        pdf.arrangePages([3, 0, 2])
        XCTAssertEqual(pdf.pdfOrder, [2, -1, 1])
        XCTAssertEqual(pdf.pageFrames.map(\.height), [2000, 2000, 700])
        XCTAssertEqual(pdf.pdfSize?.height, pdf.pageFrames.last?.maxY)
        let content = try XCTUnwrap(ReaderContent(note: pdf))
        XCTAssertEqual(content.document.pageCount, 3)
        XCTAssertEqual((0..<3).map { content.document.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }, ["Third", "", "Second"])
        XCTAssertTrue(try pdf.find("first").isEmpty)
        // Only the empty page is left.
        pdf.arrangePages([1])
        XCTAssertEqual(ReaderContent(note: pdf)?.document.pageCount, 1)
        XCTAssertFalse(pdf.canRemoveLastPage)
    }

    func testSelectsTheTextOfAPDFAndCapturesIt() throws {
        let file = URL.temporaryDirectory.appending(path: "Text.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 700, height: 1000)).writePDF(to: file) { context in
            for word in ["Benzene", "Toluene"] {
                context.beginPage()
                (word as NSString).draw(at: CGPoint(x: 100, y: 100), withAttributes: [.font: UIFont.systemFont(ofSize: 40)])
            }
        }
        // A note is twice as wide as this PDF. The second page is shown first.
        let pages = try XCTUnwrap(PDFPages(url: file, order: [1, 0]))
        let first = try XCTUnwrap(pages.text(from: CGPoint(x: 190, y: 240), to: CGPoint(x: 700, y: 250)))
        XCTAssertEqual(first.text.trimmingCharacters(in: .whitespacesAndNewlines), "Toluene")
        XCTAssertTrue(CGRect(x: 180, y: 180, width: 400, height: 130).contains(try XCTUnwrap(first.lines.first)))
        let second = try XCTUnwrap(pages.text(from: CGPoint(x: 190, y: 2256), to: CGPoint(x: 700, y: 2266)))
        XCTAssertEqual(second.text.trimmingCharacters(in: .whitespacesAndNewlines), "Benzene")

        let store = NoteStore()
        let id = try XCTUnwrap(store.importPDF(file))
        let note = try XCTUnwrap(store.notes.first { $0.id == id })
        defer { store.delete(note) }
        let capture = XCTAttachment(image: note.capture(CGRect(x: 180, y: 180, width: 400, height: 130)))
        capture.name = "x2 capture"
        capture.lifetime = .keepAlways
        add(capture)
        XCTAssertEqual(note.capture(CGRect(x: 0, y: 0, width: 400, height: 100)).size, CGSize(width: 1200, height: 300))
    }

    func testFoldersKeepTheirNotes() throws {
        let store = NoteStore()
        let folder = Folder(name: "화학")
        store.save(folder)
        let id = store.add(in: folder.id)
        let opened = NoteStore()
        XCTAssertEqual(opened.folders.first { $0.id == folder.id }?.name, "화학")
        XCTAssertEqual(opened.notes(in: folder.id).map(\.id), [id])
        XCTAssertFalse(opened.notes(in: nil).contains { $0.id == id })
        opened.delete(folder)
        let note = try XCTUnwrap(opened.notes(in: nil).first { $0.id == id })
        opened.delete(note)
        XCTAssertNil(opened.error)
    }

    func testHandsWritingToAnotherAppAndCleansTheAnswer() throws {
        let png = sampleNote().drawing.png(of: CGRect(x: 0, y: 0, width: 100, height: 50))
        for isStructure in [false, true] {
            let image = try XCTUnwrap(UIImage(data: Handoff(png: png, area: .zero, isStructure: isStructure).image))
            XCTAssertEqual(image.size.width, 1600)
            // The instructions are above the handwriting, which is 800 high.
            XCTAssertGreaterThan(image.size.height, 800 + 150)
            let shot = XCTAttachment(image: image)
            shot.name = "h0 handed over \(isStructure ? "structure" : "text")"
            shot.lifetime = .keepAlways
            add(shot)
        }
        XCTAssertEqual(Handoff.clean("```text\n물은 H₂O\n2H₂ + O₂\n```\n"), "물은 H₂O\n2H₂ + O₂")
    }

    func testKeepsToolSettingsOfOlderVersions() throws {
        let old = #"{"kind":"pen","penType":"com.apple.ink.pencil","penColor":255,"penWidth":2,"highlighterColor":1,"highlighterWidth":0,"erasesStrokes":false}"#
        let highlighter = try XCTUnwrap(ToolSettings.decode(Data(#"{"kind":"highlighter"}"#.utf8)))
        XCTAssertEqual(highlighter.pen, .marker)
        let settings = try XCTUnwrap(ToolSettings.decode(Data(old.utf8)))
        XCTAssertEqual(settings.penColor, 255)
        XCTAssertEqual(settings.penWidths, ToolSettings().penWidths)
    }

    func testTypedTextWrapsAndKeepsItsLinesWhenResized() throws {
        var typed = Formula(
            text: "one two three four five six", ink: PKDrawing(), origin: CGPoint(x: 50, y: 60), fontSize: 20, wrapWidth: 120)
        let before = try XCTUnwrap(typed.layout?.frame)
        XCTAssertEqual(before.origin, CGPoint(x: 50, y: 60))
        XCTAssertLessThanOrEqual(before.width, 120)
        XCTAssertGreaterThan(before.height, 40)
        typed.scaleText(by: 2)
        XCTAssertEqual(typed.wrapWidth, 240)
        XCTAssertEqual(try XCTUnwrap(typed.layout?.frame.height), before.height * 2, accuracy: 6)
        XCTAssertFalse(typed.isBlankTyping)
    }

    func testCleansRoughShapes() throws {
        /// Walks along the corners with a trembling hand.
        func rough(_ corners: [CGPoint], tremble: CGFloat = 2) -> [CGPoint] {
            zip(corners, corners.dropFirst()).enumerated().flatMap { side, ends in
                (0..<30).map { step in
                    let part = CGFloat(step) / 30
                    let off = tremble * sin(CGFloat(side * 30 + step) * 0.7)
                    return CGPoint(
                        x: ends.0.x + (ends.1.x - ends.0.x) * part + off, y: ends.0.y + (ends.1.y - ends.0.y) * part - off)
                }
            }
        }
        func around(_ count: Int, turned: CGFloat = 0, uneven: CGFloat = 0) -> [CGPoint] {
            (0...count).map { index in
                let angle = CGFloat(index % count) * 2 * .pi / CGFloat(count) - .pi / 2 + turned
                let radius = 100 + uneven * (index % 2 == 0 ? 1 : -1)
                return CGPoint(x: 300 + radius * cos(angle), y: 300 + radius * sin(angle))
            }
        }

        let benzene = try XCTUnwrap(cleanShape(rough(around(6, turned: 0.08, uneven: 6))))
        XCTAssertEqual(benzene.points.count, 7)
        let sides = zip(benzene.points, benzene.points.dropFirst()).map { hypot($0.x - $1.x, $0.y - $1.y) }
        XCTAssertEqual(try XCTUnwrap(sides.min()), try XCTUnwrap(sides.max()), accuracy: 0.01)
        // Upright, with a corner at the top.
        XCTAssertTrue(benzene.points.contains { abs($0.x - 300) < 5 && abs($0.y - 200) < 10 })

        XCTAssertEqual(cleanShape(rough(around(5)))?.points.count, 6)
        XCTAssertEqual(cleanShape(rough(around(3)))?.points.count, 4)
        XCTAssertEqual(cleanShape(rough(around(40)))?.hasCorners, false)
        // Begun in the middle of a side.
        let box = [(200, 100), (300, 104), (297, 200), (100, 203), (102, 98), (195, 100)].map { CGPoint(x: $0.0, y: $0.1) }
        let clean = try XCTUnwrap(cleanShape(rough(box, tremble: 1)))
        XCTAssertEqual(clean.points.count, 5)
        XCTAssertEqual(clean.points[0].y, clean.points[1].y)

        // However uneven it was drawn, in both directions. Only four corners may keep different sides.
        func sideLengths(_ corners: [(CGFloat, CGFloat)]) throws -> [CGFloat] {
            let places = corners.map { CGPoint(x: $0.0, y: $0.1) }
            let points = try XCTUnwrap(cleanShape(rough(places + [places[0]], tremble: 1))).points
            return zip(points, points.dropFirst()).map { hypot($0.x - $1.x, $0.y - $1.y) }
        }
        let uneven: [[(CGFloat, CGFloat)]] = [
            [(100, 100), (100, 300), (400, 300)],
            [(200, 100), (380, 180), (330, 300), (120, 300), (90, 200)],
            [(100, 200), (180, 100), (340, 100), (420, 200), (340, 300), (180, 300)]
        ]
        for corners in uneven {
            for lengths in [try sideLengths(corners), try sideLengths(corners.reversed())] {
                XCTAssertEqual(lengths.count, corners.count)
                XCTAssertEqual(try XCTUnwrap(lengths.min()), try XCTUnwrap(lengths.max()), accuracy: 0.01)
            }
        }
        let oblong = try sideLengths([(100, 100), (400, 103), (398, 200), (102, 202)])
        XCTAssertEqual(oblong[0] / oblong[1], 3, accuracy: 0.2)

        let line = try XCTUnwrap(cleanShape(rough([CGPoint(x: 100, y: 100), CGPoint(x: 400, y: 110)])))
        XCTAssertEqual(line.points.count, 2)
        XCTAssertEqual(line.points[0].y, line.points[1].y, accuracy: 0.01)
        let arrow = try XCTUnwrap(cleanShape(rough(
            [(100, 100), (300, 104), (270, 80), (299, 103), (272, 128)].map { CGPoint(x: $0.0, y: $0.1) }, tremble: 1)))
        XCTAssertEqual(arrow.points.count, 5)
        XCTAssertEqual(arrow.points[1], arrow.points[3])
        XCTAssertEqual(arrow.points[2].x, arrow.points[4].x, accuracy: 0.01)
        // The bonds of a carbon chain.
        XCTAssertEqual(cleanShape(rough([(0, 100), (90, 50), (180, 100), (270, 50)].map { CGPoint(x: $0.0, y: $0.1) }))?.points.count, 4)

        // A line that is a little bent.
        XCTAssertEqual(cleanShape((0...60).map {
            CGPoint(x: CGFloat($0) * 5, y: 100 + 18 * sin(CGFloat($0) * .pi / 60))
        })?.points.count, 2)

        // An arc, as in a curved arrow, and something tiny stay as they are.
        XCTAssertNil(cleanShape((0..<60).map { CGPoint(x: 100 * cos(CGFloat($0) * 0.05), y: 100 * sin(CGFloat($0) * 0.05)) }))
        XCTAssertNil(cleanShape([CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 0), CGPoint(x: 10, y: 1)]))

        // Dragging on after the hold: a line follows the tip and snaps to level and upright, but not in between.
        func end(_ x: CGFloat, _ y: CGFloat) -> CGPoint? {
            line.resized(from: line.points[1], to: CGPoint(x: line.points[0].x + x, y: line.points[0].y + y))?.points.last
        }
        XCTAssertEqual(try XCTUnwrap(end(500, 50)).y, line.points[0].y, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(end(-20, 300)).x, line.points[0].x, accuracy: 0.01)
        XCTAssertEqual(end(200, 100), CGPoint(x: line.points[0].x + 200, y: line.points[0].y + 100))
        XCTAssertNil(end(2, 2))
        // An arrow gets longer, with the same head.
        let longer = try XCTUnwrap(arrow.resized(from: arrow.points[4], to: CGPoint(x: arrow.points[4].x + 100, y: arrow.points[4].y)))
        XCTAssertEqual(longer.points[0], arrow.points[0])
        XCTAssertEqual(longer.points[1].x, arrow.points[1].x + 100, accuracy: 0.01)
        XCTAssertEqual(longer.points[1].x - longer.points[2].x, arrow.points[1].x - arrow.points[2].x, accuracy: 0.01)
        // A ring grows around its center.
        let (corner, opposite) = (benzene.points[0], benzene.points[3])
        let middle = CGPoint(x: (corner.x + opposite.x) / 2, y: (corner.y + opposite.y) / 2)
        let double = try XCTUnwrap(benzene.resized(
            from: corner, to: CGPoint(x: 2 * corner.x - middle.x, y: 2 * corner.y - middle.y)))
        for (old, new) in zip(benzene.points, double.points) {
            XCTAssertEqual(new.x - middle.x, 2 * (old.x - middle.x), accuracy: 0.1)
            XCTAssertEqual(new.y - middle.y, 2 * (old.y - middle.y), accuracy: 0.1)
        }

        // The drawn stroke reaches the corners.
        let stroke = benzene.stroke(with: PKInkingTool(.pen, color: .black, width: 3))
        for corner in benzene.points {
            XCTAssertTrue(stroke.path.interpolatedPoints(by: .distance(1)).contains {
                hypot($0.location.x - corner.x, $0.location.y - corner.y) < 1.5
            })
        }
    }

    func testJoinsLinesToCornersAndFindsShapes() throws {
        let page = CGSize(width: 1000, height: 1000)
        let tool = PKInkingTool(.pen, color: .black, width: 3)
        let shapes = [
            ShapeKind.rectangle.shapes(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 300, y: 200)),
            ShapeKind.benzene.shapes(at: CGPoint(x: 600, y: 600), size: 200, on: page)
        ].flatMap { $0 }
        let handwriting = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: (0..<40).map {
            PKStrokePoint(
                location: CGPoint(x: 100 + CGFloat($0) * 5, y: 800), timeOffset: Double($0) / 240, size: CGSize(width: 3, height: 3),
                opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }, creationDate: Date()))
        // Also after it was saved.
        let drawing = try PKDrawing(data: PKDrawing(strokes: shapes.map { $0.stroke(with: tool) } + [handwriting]).dataRepresentation())
        XCTAssertEqual(drawing.strokes.map(\.isShape), [true, true, true, true, true, false])

        // On a line, inside, and all parts of benzene, but not beside them or on handwriting.
        XCTAssertEqual(drawing.shape(at: CGPoint(x: 200, y: 105), within: 10), [0])
        XCTAssertEqual(drawing.shape(at: CGPoint(x: 200, y: 150), within: 10), [0])
        XCTAssertEqual(drawing.shape(at: CGPoint(x: 600, y: 600), within: 10), [1, 2, 3, 4])
        // On one of the lines inside.
        XCTAssertEqual(drawing.shape(at: CGPoint(x: 669, y: 600), within: 5), [1, 2, 3, 4])
        XCTAssertEqual(drawing.shape(at: CGPoint(x: 400, y: 150), within: 10), [])
        XCTAssertEqual(drawing.shape(at: CGPoint(x: 200, y: 800), within: 10), [])

        let vertices = drawing.vertices
        for corner in shapes[0].points + shapes[1].points {
            XCTAssertTrue(vertices.contains { hypot($0.x - corner.x, $0.y - corner.y) < 0.5 }, "\(corner)")
        }
        for end in shapes[2].points {
            XCTAssertFalse(vertices.contains { hypot($0.x - end.x, $0.y - end.y) < 0.5 }, "\(end)")
        }
        // Both ends jump to corners, even when that is not quite level. Far from them the line stays level.
        func line(_ start: CGPoint, _ end: CGPoint) -> [CGPoint] {
            ShapeKind.line.shapes(from: start, to: end)[0].snapped(to: vertices, within: 16).points
        }
        let joined = line(CGPoint(x: 308, y: 195), CGPoint(x: 595, y: 510))
        XCTAssertEqual(joined[0].x, 300, accuracy: 0.5)
        XCTAssertEqual(joined[0].y, 200, accuracy: 0.5)
        XCTAssertEqual(joined[1].x, 600, accuracy: 0.5)
        XCTAssertEqual(joined[1].y, 500, accuracy: 0.5)
        let level = line(CGPoint(x: 305, y: 105), CGPoint(x: 700, y: 110))
        XCTAssertEqual(level[0].x, 300, accuracy: 0.5)
        XCTAssertEqual(level[0].y, level[1].y, accuracy: 0.01)
        XCTAssertEqual(line(CGPoint(x: 400, y: 300), CGPoint(x: 700, y: 400)), [CGPoint(x: 400, y: 300), CGPoint(x: 700, y: 400)])

        // Twice the size with a line of the same width.
        let box = drawing.strokes[0]
        let larger = box.resized(by: CGAffineTransform(scaleX: 2, y: 2))
        XCTAssertTrue(larger.isShape)
        XCTAssertEqual(larger.renderBounds.width, 400, accuracy: 15)
        XCTAssertEqual(try XCTUnwrap(larger.path.first).size.width, try XCTUnwrap(box.path.first).size.width, accuracy: 0.1)

        // Turned by 20 degrees it stays a shape. Turned back roughly, it is exactly level again.
        let degree = CGFloat.pi / 180
        XCTAssertEqual(levelTurn(20 * degree, from: 0), 20 * degree, accuracy: 0.0001)
        XCTAssertEqual(levelTurn(-18 * degree, from: 20 * degree), -20 * degree, accuracy: 0.0001)
        XCTAssertEqual(levelTurn(43 * degree, from: 0), 45 * degree, accuracy: 0.0001)
        let turned = PKDrawing(strokes: [box.resized(by: CGAffineTransform(rotationAngle: 20 * degree))])
        XCTAssertTrue(turned.strokes[0].isShape)
        // The longest side can run either way.
        let away = (turned.slant - PKDrawing(strokes: [box]).slant) / degree
        XCTAssertEqual(away - (away / 90).rounded(.down) * 90, 20, accuracy: 0.5)
    }

    func testMakesShapesToPlace() throws {
        let page = CGSize(width: 600, height: 800)
        for kind in ShapeKind.allCases {
            // Near a corner of the page it still fits.
            for point in [CGPoint(x: 300, y: 400), .zero, CGPoint(x: 600, y: 800)] {
                for shape in kind.shapes(at: point, size: 120, on: page) {
                    for corner in shape.points {
                        XCTAssertTrue(CGRect(origin: .zero, size: page).insetBy(dx: -0.01, dy: -0.01).contains(corner), kind.name)
                    }
                }
            }
        }
        let corners: [ShapeKind: Int] = [.triangle: 3, .pentagon: 5, .hexagon: 6, .benzene: 6]
        for (kind, count) in corners {
            let points = try XCTUnwrap(kind.shapes(from: .zero, to: CGPoint(x: 200, y: 160)).first).points
            let sides = zip(points, points.dropFirst()).map { hypot($0.x - $1.x, $0.y - $1.y) }
            XCTAssertEqual(sides.count, count)
            XCTAssertEqual(try XCTUnwrap(sides.min()), try XCTUnwrap(sides.max()), accuracy: 0.01)
        }
        let box = ShapeKind.rectangle.shapes(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 210, y: 60))[0].points
        XCTAssertEqual(box[2], CGPoint(x: 210, y: 60))

        // Every pen shows them, also at its thinnest.
        for pen in ToolSettings.pens {
            let tool = PKInkingTool(pen.type, color: .black, width: pen.type.validWidthRange.lowerBound)
            let ink = PKDrawing(strokes: ShapeKind.line.shapes(at: CGPoint(x: 60, y: 50), size: 100, on: page).map { $0.stroke(with: tool) })
            let drawn = ink.ink(in: CGRect(x: 0, y: 30, width: 120, height: 40), scale: 2)
            let shot = XCTAttachment(image: drawn)
            shot.name = "w0 \(pen.name)"
            shot.lifetime = .keepAlways
            add(shot)
            let picture = try XCTUnwrap(drawn.cgImage)
            let context = try XCTUnwrap(CGContext(
                data: nil, width: 240, height: 80, bitsPerComponent: 8, bytesPerRow: 960,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(picture, in: CGRect(x: 0, y: 0, width: 240, height: 80))
            // Kept by the context, a pointer to an array would only be valid during the call.
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            let shown = stride(from: 3, to: 240 * 80 * 4, by: 4).filter { bytes[$0] > 60 }.count
            XCTAssertGreaterThan(shown, 100, pen.name)
        }
    }

    private final class FakeTouch: UITouch {
        let kind: UITouch.TouchType
        var place: CGPoint
        init(_ kind: UITouch.TouchType, at place: CGPoint) {
            self.kind = kind
            self.place = place
            super.init()
        }
        override var type: UITouch.TouchType { kind }
        override func location(in view: UIView?) -> CGPoint { place }
    }

    func testNoticesAHeldPencilWhileThePalmRests() {
        let hold = HoldRecognizer()
        var held: [[CGPoint]] = []
        hold.onHold = {
            held.append($0)
            return true
        }
        let event = UIEvent()
        func wait(_ seconds: TimeInterval) {
            // The mode of the run loop while a scroll view follows a touch.
            let end = Date(timeIntervalSinceNow: seconds)
            while Date() < end { RunLoop.main.run(mode: .tracking, before: Date(timeIntervalSinceNow: 0.05)) }
        }
        func draw(_ kind: UITouch.TouchType) -> FakeTouch {
            let tip = FakeTouch(kind, at: .zero)
            hold.touchesBegan([tip], with: event)
            for step in 1...10 {
                tip.place.x = CGFloat(step) * 20
                hold.touchesMoved([tip], with: event)
            }
            return tip
        }
        let palm = [FakeTouch(.direct, at: CGPoint(x: 300, y: 300)), FakeTouch(.direct, at: CGPoint(x: 340, y: 320))]
        hold.touchesBegan([palm[0]], with: event)
        // Twice, because the palm stays down between two strokes.
        for count in 1...2 {
            let pencil = draw(.pencil)
            if count == 1 { hold.touchesBegan([palm[1]], with: event) }
            wait(1.2)
            XCTAssertEqual(held.count, count)
            XCTAssertEqual(held.last?.count, 11)
            // Reported only once.
            pencil.place.x += 30
            hold.touchesMoved([pencil], with: event)
            wait(1.2)
            XCTAssertEqual(held.count, count)
            hold.touchesEnded([pencil], with: event)
        }
        // Lifted without a rest.
        hold.touchesEnded([draw(.pencil)], with: event)
        wait(1.2)
        XCTAssertEqual(held.count, 2)
        // A finger beside others does not draw.
        _ = draw(.direct)
        wait(1.2)
        XCTAssertEqual(held.count, 2)
    }

    private func openEditor(with kind: ToolSettings.Kind, store: NoteStore, note: Note) throws -> (UIWindow, PKCanvasView, NoteCanvas.Coordinator, HoldRecognizer) {
        var tools = ToolSettings()
        tools.kind = kind
        tools.save()
        let scene = try XCTUnwrap(waitFor { UIApplication.shared.connectedScenes.first as? UIWindowScene })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: NavigationStack { NoteEditor(note: store.binding(for: note)) })
        window.makeKeyAndVisible()
        let canvas = try XCTUnwrap(waitFor { self.find(PKCanvasView.self, in: window) })
        let hold = try XCTUnwrap(waitFor { canvas.gestureRecognizers?.lazy.compactMap { $0 as? HoldRecognizer }.first { $0.isEnabled } })
        return (window, canvas, try XCTUnwrap(canvas.delegate as? NoteCanvas.Coordinator), hold)
    }

    func testStraightensAFinishedStrokeThatEndedWithARest() throws {
        let old = ToolSettings.load()
        defer { old.save() }
        let store = NoteStore()
        let id = store.add()
        let note = try XCTUnwrap(store.notes.first { $0.id == id })
        defer { store.delete(note) }
        let (window, canvas, coordinator, hold) = try openEditor(with: .pen, store: store, note: note)
        defer { window.isHidden = true }
        let places = (0...30).map { CGPoint(x: 100 + CGFloat($0) * 10, y: 300 + CGFloat($0) * 0.4) }
        /// A stroke that took 0.3 seconds, the way PencilKit reports it.
        func draw(rest: TimeInterval, noticed: Bool = false, dragged: CGPoint? = nil) {
            coordinator.canvasViewDidBeginUsingTool(canvas)
            // Touches that report another place than the ink must not move the shape there.
            if noticed { XCTAssertTrue(hold.onHold(places.map { CGPoint(x: $0.x + 500, y: $0.y + 900) })) }
            if noticed {
                // Hides the ink that the canvas draws below the shape.
                let layers = canvas.subviews.compactMap { $0 as? TextLayer }.first?.layer.sublayers ?? []
                XCTAssertTrue(layers.contains { $0.zPosition == -1 && $0.contents != nil })
            }
            if let dragged { hold.onMove(CGPoint(x: dragged.x + 500, y: dragged.y + 900)) }
            let points = (places + (dragged.map { [$0] } ?? [])).enumerated().map { index, place in
                PKStrokePoint(
                    location: place, timeOffset: Double(index) * 0.01, size: CGSize(width: 3, height: 3), opacity: 1, force: 1,
                    azimuth: 0, altitude: .pi / 2)
            }
            coordinator.canvasViewDidEndUsingTool(canvas)
            canvas.drawing.strokes.append(PKStroke(
                ink: PKInk(.pen, color: .black),
                path: PKStrokePath(controlPoints: points, creationDate: Date(timeIntervalSinceNow: -0.3 - rest))))
            coordinator.canvasViewDrawingDidChange(canvas)
            RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        }
        func isCovered() -> Bool {
            canvas.subviews.compactMap { $0 as? TextLayer }.first?.layer.sublayers?.contains { $0.zPosition == -1 } == true
        }
        func drops() -> [CGFloat] {
            canvas.drawing.strokes.map { abs(($0.path.last?.location.y ?? 0) - ($0.path.first?.location.y ?? 0)) }
        }
        draw(rest: 0)
        XCTAssertEqual(drops().map { $0 > 5 }, [true])
        draw(rest: 0.8)
        XCTAssertEqual(drops().map { $0 > 5 }, [true, false])
        // Noticed while drawing.
        draw(rest: 0.8, noticed: true)
        XCTAssertEqual(drops().map { $0 > 5 }, [true, false, false])
        XCTAssertEqual(store.notes.first { $0.id == id }?.drawing.strokes.count, 3)
        XCTAssertEqual(ShapeLog.lines.prefix(3).map { $0.contains("보정함") }, [true, true, false])
        for stroke in canvas.drawing.strokes {
            XCTAssertEqual(stroke.renderBounds.midX, 250, accuracy: 5)
            XCTAssertEqual(stroke.renderBounds.midY, 306, accuracy: 10)
        }
        canvas.undoManager?.undo()
        XCTAssertEqual(drops().map { $0 > 5 }, [true, false, true])
        XCTAssertFalse(isCovered())
        // Held, then dragged to another length, nearly upright.
        draw(rest: 0, noticed: true, dragged: CGPoint(x: 110, y: 500))
        let path = try XCTUnwrap(canvas.drawing.strokes.last?.path)
        XCTAssertEqual(try XCTUnwrap(path.first).location.x, 100, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(path.first).location.y, 300, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(path.last).location.x, 100, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(path.last).location.y, 500, accuracy: 1)
    }

    func testShowsWhereTheEraserIs() throws {
        let old = ToolSettings.load()
        defer { old.save() }
        let store = NoteStore()
        let id = store.add()
        let note = try XCTUnwrap(store.notes.first { $0.id == id })
        defer { store.delete(note) }
        let (window, canvas, _, hold) = try openEditor(with: .eraser, store: store, note: note)
        defer { window.isHidden = true }
        XCTAssertFalse(hold.requiresExclusiveTouchType)
        let mark = try XCTUnwrap(find(TextLayer.self, in: canvas)?.layer.sublayers?.first { $0.name == "eraser" } as? CAShapeLayer)
        let pencil = FakeTouch(.pencil, at: CGPoint(x: 200, y: 200))
        hold.touchesBegan([pencil], with: UIEvent())
        pencil.place = CGPoint(x: 300, y: 250)
        hold.touchesMoved([pencil], with: UIEvent())
        XCTAssertEqual(try XCTUnwrap(mark.path?.boundingBox.midX), 300, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(mark.path?.boundingBox.midY), 250, accuracy: 0.1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let picture = XCTAttachment(image: UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        })
        picture.name = "y1 eraser"
        picture.lifetime = .keepAlways
        add(picture)
        hold.touchesEnded([pencil], with: UIEvent())
        XCTAssertNil(mark.path)
    }

    func testTapesMoveWithTheirPageAndCoverIt() throws {
        var note = sampleNote()
        note.pageCount = 2
        XCTAssertTrue(note.canRemoveLastPage)
        note.tapes = [Tape(frame: CGRect(x: 0, y: 0, width: 200, height: 100))]
        note.arrangePages([1, 0])
        XCTAssertEqual(note.tapes?.first?.frame.minY, note.pageFrames[1].minY)
        XCTAssertFalse(note.canRemoveLastPage)
        note = try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(note))

        func pixel() throws -> [UInt8] {
            let image = try XCTUnwrap(note.capture(CGRect(x: 60, y: note.pageFrames[1].minY + 60, width: 20, height: 20)).cgImage)
            var bytes = [UInt8](repeating: 0, count: 4)
            let context = try XCTUnwrap(CGContext(
                data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return Array(bytes[0..<3])
        }
        XCTAssertLessThan(try pixel()[2], 200)
        note.tapes?[0].isHiding = false
        XCTAssertGreaterThan(try pixel()[2], 250)
    }

    func testFindsTextsHandwritingAndPDFs() throws {
        XCTAssertEqual("H₂ SO₄".searchKey, "h2so4")
        var note = sampleNote()
        note.placeText(note.formulas[0].id)
        XCTAssertEqual(try note.find("h2o").count, 1)
        XCTAssertEqual(try note.find(" ").count, 0)

        note = Note(drawing: hello(at: CGPoint(x: 300, y: 2500)), pageCount: 2)
        defer { try? FileManager.default.removeItem(at: note.linesURL) }
        let read = try note.handwriting()
        print("READ", read.map(\.guesses))
        let place = try XCTUnwrap(note.find("hello").first)
        XCTAssertTrue(CGRect(x: 250, y: 2450, width: 450, height: 180).contains(place), "\(place)")
        // From now on it comes from the file, until the page changes.
        let data = try String(contentsOf: note.linesURL, encoding: .utf8)
        try data.replacingOccurrences(of: read[0].guesses[0], with: "stored").write(to: note.linesURL, atomically: true, encoding: .utf8)
        XCTAssertEqual(try note.find("stored").count, 1)
        note.drawing.strokes.removeLast()
        XCTAssertEqual(try note.find("stored").count, 0)

        let file = URL.temporaryDirectory.appending(path: "Find.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 700, height: 1000)).writePDF(to: file) { context in
            for word in ["Benzene ring", "Toluene"] {
                context.beginPage()
                (word as NSString).draw(at: CGPoint(x: 100, y: 100), withAttributes: [.font: UIFont.systemFont(ofSize: 40)])
            }
        }
        let found = try XCTUnwrap(try PDFPages(url: file, order: [1, 0])?.find("BENZENE"))
        XCTAssertEqual(found.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(found.first).minY, 2016)
    }

    func testReadsTheTableOfContents() throws {
        // Written by hand, so that this only tests reading and not how PDFKit writes an outline.
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R /Outlines 5 0 R >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] >>",
            "<< /Type /Outlines /First 6 0 R /Last 7 0 R /Count 2 >>",
            "<< /Title (Direct) /Parent 5 0 R /Next 7 0 R /Dest [3 0 R /XYZ 0 200 0] >>",
            "<< /Title (Action) /Parent 5 0 R /Prev 6 0 R /A << /S /GoTo /D [4 0 R /XYZ 0 200 0] >> >>"
        ]
        var text = "%PDF-1.4\n"
        var table = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for (index, object) in objects.enumerated() {
            table += String(format: "%010d 00000 n \n", text.utf8.count)
            text += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let start = text.utf8.count
        text += table + "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
        let file = URL.temporaryDirectory.appending(path: "Outline.pdf")
        try Data(text.utf8).write(to: file)
        XCTAssertEqual(outline(of: file).map(\.title), ["Direct", "Action"])
        XCTAssertEqual(outline(of: file).map(\.page), [0, 1])
    }

    func testReaderShowsThePDFWithItsWriting() throws {
        let source = URL.temporaryDirectory.appending(path: "Reader source.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 700, height: 1000)).writePDF(to: source) { context in
            for word in ["First", "Second", "Third"] {
                context.beginPage()
                (word as NSString).draw(at: CGPoint(x: 100, y: 100), withAttributes: [.font: UIFont.systemFont(ofSize: 40)])
            }
        }
        // As in PDFs of other apps: a turned page, and one that shows only a part.
        let made = try XCTUnwrap(PDFDocument(url: source))
        made.page(at: 1)?.rotation = 90
        made.page(at: 2)?.setBounds(CGRect(x: 50, y: 300, width: 600, height: 650), for: .cropBox)
        let file = URL.temporaryDirectory.appending(path: "Reader.pdf")
        XCTAssertTrue(made.write(to: file))

        let store = NoteStore()
        let id = try XCTUnwrap(store.importPDF(file))
        var note = try XCTUnwrap(store.notes.first { $0.id == id })
        defer { store.delete(note) }
        note.arrangePages([2, 0, 1])
        let frames = note.pageFrames
        let pen = PKInkingTool(.pen, color: .red, width: 20)
        note.drawing = PKDrawing(strokes: frames.map { frame in
            CleanShape(points: [CGPoint(x: 300, y: frame.minY + 500), CGPoint(x: 700, y: frame.minY + 500)]).stroke(with: pen)
        })
        note.tapes = [Tape(frame: CGRect(x: 900, y: frames[1].minY + 700, width: 300, height: 200))]
        let content = try XCTUnwrap(ReaderContent(note: note))
        XCTAssertEqual(content.document.pageCount, 3)
        XCTAssertEqual((0..<3).map { content.document.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) }, ["Third", "First", "Second"])
        XCTAssertFalse(content.isOutdated(for: note, marks: [], currentMark: 0))
        XCTAssertTrue(content.isOutdated(for: note, marks: [.zero], currentMark: 0))
        XCTAssertNotNil(content.tape(at: CGPoint(x: 1000, y: frames[1].minY + 800)))

        // Every page must look as it does on the canvas.
        for (position, frame) in frames.enumerated() {
            let size = CGSize(width: 350, height: 350 * frame.height / frame.width)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let page = try XCTUnwrap(content.document.page(at: position))
            let read = draw(page, size: size)
            let written = note.capture(frame)
            let both = UIGraphicsImageRenderer(size: CGSize(width: 720, height: size.height), format: format).image { _ in
                read.draw(at: .zero)
                written.draw(in: CGRect(x: 370, y: 0, width: size.width, height: size.height))
            }
            let picture = XCTAttachment(image: both)
            picture.name = "x3 reader and canvas \(position)"
            picture.lifetime = .keepAlways
            add(picture)
            // The red line, a quarter of its size: y 125, x 75 to 175.
            for (x, isRed) in [(100, true), (150, true), (60, false)] {
                let color = try pixel(of: read, x: x, y: 125)
                XCTAssertEqual(color[0] > 200 && color[1] < 100, isRed, "page \(position) at \(x): \(color)")
            }
        }

        // A note without a PDF has one made of its paper.
        var blank = sampleNote()
        blank.pageCount = 2
        blank.paper = .grid
        let made2 = try XCTUnwrap(ReaderContent(note: blank))
        XCTAssertEqual(made2.document.pageCount, 2)
        XCTAssertEqual(made2.pages.frames[1].minY, blank.pageFrames[1].minY, accuracy: 1)
    }

    func testDrawsEveryPaperInEveryColor() throws {
        XCTAssertEqual(Paper.colors.map { Paper.isDark($0.color) }, [false, false, true])
        for (name, color) in Paper.colors + [("Own", 0x2E5E4E)] {
            var pictures: Set<Data> = []
            for paper in Paper.allCases {
                let picture = try XCTUnwrap(Note(pageCount: 1, paper: paper, paperColor: color).thumbnail(of: 0))
                let corner = try pixel(of: picture, x: 2, y: 2)
                XCTAssertEqual(Int(corner[0]), color >> 16, accuracy: 30, "\(name) \(paper)")
                pictures.insert(try XCTUnwrap(picture.pngData()))
                let shown = XCTAttachment(image: picture)
                (shown.name, shown.lifetime) = ("paper \(color) \(paper)", .keepAlways)
                add(shown)
            }
            XCTAssertEqual(pictures.count, Paper.allCases.count)
        }
    }

    func testWritingStaysVisibleOnDarkPaper() throws {
        func line(_ y: CGFloat, _ color: UIColor) -> PKStroke {
            CleanShape(points: [CGPoint(x: 100, y: y), CGPoint(x: 300, y: y)]).stroke(with: PKInkingTool(.monoline, color: color, width: 6))
        }
        func colors(_ note: Note) -> [Int] { note.drawing.strokes.map { Color($0.ink.color).hex } }
        // The last line is on a sticky note.
        var note = Note(
            drawing: PKDrawing(strokes: [line(100, .black), line(200, .red), line(600, .black)]),
            formulas: [Formula(text: "H₂O", ink: PKDrawing(), origin: CGPoint(x: 100, y: 300), fontSize: 60)],
            pageCount: 1, paper: .grid, cards: [Card(frame: CGRect(x: 50, y: 500, width: 300, height: 200), color: 0xFAE16B)])
        let old = note
        note.setPaper(.lined, color: 0x1C1C1E)
        XCTAssertTrue(note.isDark(page: 0))
        XCTAssertEqual(colors(note), [0xFFFFFF, 0xFF0000, 0])
        XCTAssertEqual(note.formulas[0].inkColor(onDark: true), .white)
        note = try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(note))
        XCTAssertEqual(note.paperColor, 0x1C1C1E)
        let picture = note.capture(CGRect(x: 0, y: 0, width: 400, height: 800))
        let scale = CGFloat(try XCTUnwrap(picture.cgImage).width) / 400
        let (ink, note2) = (try pixel(of: picture, x: Int(200 * scale), y: Int(100 * scale)), try pixel(of: picture, x: Int(200 * scale), y: Int(600 * scale)))
        XCTAssertGreaterThan(ink[0], 200)
        XCTAssertLessThan(note2[0], 60)

        // Read as black on white.
        let png = try XCTUnwrap(UIImage(data: PKDrawing(strokes: [note.drawing.strokes[0]]).png(of: CGRect(x: 100, y: 50, width: 200, height: 100))))
        XCTAssertLessThan(try pixel(of: png, x: 800, y: 400)[0], 60)

        note.setPaper(.grid, color: Paper.white)
        XCTAssertNil(note.paperColor)
        XCTAssertEqual(colors(note), colors(old))

        var tools = ToolSettings()
        tools.onDark = true
        XCTAssertEqual(tools.color, 0xFFFFFF)
        tools.color = 0x123456
        tools.onDark = false
        XCTAssertEqual(tools.color, 0)
    }

    /// Like the reader, which does not use the thumbnails of PDFKit.
    private func draw(_ page: PDFPage, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let box = page.bounds(for: .cropBox)
            let width = page.rotation % 180 == 0 ? box.width : box.height
            context.cgContext.translateBy(x: 0, y: size.height)
            context.cgContext.scaleBy(x: size.width / width, y: -size.width / width)
            page.draw(with: .cropBox, to: context.cgContext)
        }
    }

    private func pixel(of image: UIImage, x: Int, y: Int) throws -> [UInt8] {
        let part = try XCTUnwrap(image.cgImage?.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Array(bytes[0..<3])
    }

    func testReadsAScannedPDF() throws {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        let scan = UIGraphicsImageRenderer(size: CGSize(width: 700, height: 1000), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 700, height: 1000))
            for (index, line) in ["Benzene boils here", "물은 백 도에서 끓는다"].enumerated() {
                (line as NSString).draw(
                    at: CGPoint(x: 100, y: 100 + index * 100), withAttributes: [.font: UIFont.systemFont(ofSize: 30)])
            }
        }
        let file = URL.temporaryDirectory.appending(path: "Scan \(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: PDFPages.wordsURL(for: file)) }
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 700, height: 1000)).writePDF(to: file) {
            $0.beginPage()
            scan.draw(at: .zero)
        }
        let pages = try XCTUnwrap(PDFPages(url: file))
        // The note is twice as wide as the PDF.
        let (start, end) = (CGPoint(x: 190, y: 235), CGPoint(x: 330, y: 240))
        XCTAssertNil(pages.text(from: start, to: end))
        XCTAssertTrue(pages.hasText(at: start))
        XCTAssertEqual(pages.unread(in: CGRect(x: 0, y: 0, width: 100, height: 100)), 0)
        pages.words[0] = try pages.readWords(at: 0)
        print("READ", pages.words[0]?.map(\.text) ?? [])
        XCTAssertNil(pages.unread(in: CGRect(x: 0, y: 0, width: 100, height: 100)))
        XCTAssertTrue(pages.hasText(at: CGPoint(x: 230, y: 235)))
        XCTAssertFalse(pages.hasText(at: CGPoint(x: 700, y: 1500)))
        XCTAssertEqual(pages.text(from: start, to: end)?.text, "Benzene")
        // In both directions, and over more than one line.
        XCTAssertEqual(pages.text(from: end, to: start)?.text, "Benzene")
        let both = try XCTUnwrap(pages.text(from: start, to: CGPoint(x: 1300, y: 440)))
        XCTAssertEqual(both.lines.count, 2)
        XCTAssertTrue(both.text.searchKey.contains("끓는다"), both.text)
        XCTAssertEqual(try pages.find("benzene BOILS").count, 1)
        XCTAssertEqual(try pages.find("toluene").count, 0)
    }

    func testReadsSentencesOnTheDevice() throws {
        XCTAssertEqual(try readSentences(in: hello(at: CGPoint(x: 100, y: 100))).map(\.searchKey), ["hello"])
        XCTAssertEqual(try readSentences(in: PKDrawing()), [])
        func line(_ text: String, _ x: CGFloat, _ y: CGFloat) -> WrittenLine {
            WrittenLine(guesses: [text], frame: CGRect(x: x, y: y, width: 80, height: 30))
        }
        XCTAssertEqual(joinedRows([line("끓는다", 200, 8), line("둘째 줄", 0, 60), line("물이", 0, 12)]), ["물이 끓는다", "둘째 줄"])
    }

    /// HELLO in block letters, 80 points high.
    private func hello(at corner: CGPoint) -> PKDrawing {
        let letters: [[(CGFloat, CGFloat)]] = [
            [(0, 0), (0, 80)], [(45, 0), (45, 80)], [(0, 40), (45, 40)],
            [(115, 0), (75, 0), (75, 80), (115, 80)], [(75, 40), (110, 40)],
            [(145, 0), (145, 80), (185, 80)], [(210, 0), (210, 80), (250, 80)],
            [(280, 10), (295, 0), (310, 0), (325, 10), (325, 70), (310, 80), (295, 80), (280, 70), (280, 10)]
        ]
        let pen = PKInkingTool(.pen, color: .black, width: 6)
        return PKDrawing(strokes: letters.map { letter in
            CleanShape(points: letter.map { CGPoint(x: corner.x + $0.0, y: corner.y + $0.1) }).stroke(with: pen)
        })
    }

    /// One stroke inside the converted area and one outside it.
    private func sampleNote() -> Note {
        func stroke(at x: CGFloat) -> PKStroke {
            let points = (0..<4).map { step in
                PKStrokePoint(
                    location: CGPoint(x: x + CGFloat(step) * 3, y: 25), timeOffset: Double(step) * 0.01,
                    size: CGSize(width: 2, height: 2), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }
            return PKStroke(
                ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
        }
        return Note(
            drawing: PKDrawing(strokes: [stroke(at: 40), stroke(at: 300)]),
            formulas: [Formula(text: "H₂O", area: CGRect(x: 0, y: 0, width: 100, height: 50))])
    }

    private func waitFor<T>(_ value: () -> T?) -> T? {
        for _ in 0..<100 {
            if let found = value() { return found }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        return nil
    }

    @MainActor
    func testFillsTheGaugeOnlyWithTime() throws {
        let scene = try XCTUnwrap(waitFor { UIApplication.shared.connectedScenes.first as? UIWindowScene })
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        window.isHidden = false
        let hint = PullHint()
        window.addSubview(hint)
        func show(_ part: CGFloat) { hint.show(part, start: true, flips: false, in: window.bounds) }
        func wait(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
        func shoot(_ name: String) {
            let shot = XCTAttachment(image: UIGraphicsImageRenderer(bounds: hint.bounds).image { hint.layer.render(in: $0.cgContext) })
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        // Far enough, but as quick as a swipe.
        show(3)
        XCTAssertFalse(hint.isFull)
        show(0)
        XCTAssertTrue(hint.isHidden)
        show(0.7)
        wait(2)
        XCTAssertFalse(hint.isFull)
        shoot("g1 filling")
        show(1.2)
        wait(2)
        XCTAssertTrue(hint.isFull)
        shoot("g2 full")
        // Pushed back, it does not add a page any more.
        show(0.5)
        XCTAssertFalse(hint.isFull)
        show(0)
        XCTAssertFalse(hint.isFull)
    }

    func testReadsFunctions() throws {
        func value(_ text: String, _ x: Double) throws -> Double { try XCTUnwrap(readFunction(text), text)(x) }
        for (text, x, wanted) in [
            ("y = x² − 2x + 1", 3, 4), ("f(x)=2x^2", 3, 18), ("-x^2", 2, -4), ("1/2x", 4, 2), ("(x+1)(x−1)", 3, 8),
            ("2^-x", 1, 0.5), ("2^3^2", 0, 512), ("|x - 3| + 1", 1, 3), ("2|x|", -2, 4), ("√(x+1)", 8, 3), ("x·3 ÷ 2", 4, 6),
            ("sin 2x", .pi / 4, 1), ("2sin x cos x", .pi / 4, 1), ("sin²x + cos²x", 0.7, 1), ("ln e^x", 2, 2), ("log 100", 0, 2),
            ("e^(-x)", 0, 1), ("x⁻¹", 4, 0.25), ("2πx", 1, 2 * .pi), ("arctan(1)", 0, .pi / 4), ("X", 5, 5), ("sin(x)^2", .pi / 2, 1)
        ] as [(String, Double, Double)] {
            XCTAssertEqual(try value(text, x), wanted, accuracy: 1e-9, text)
        }
        XCTAssertEqual(try value("y = e²ˣ", 1), M_E * M_E, accuracy: 1e-9)
        for text in ["", "y =", "H₂O", "x +", "(x", "x)", "2 = x", "x = y = 2", "1.2.3", "|x", "a x", "sin"] {
            XCTAssertNil(readFunction(text), text)
        }
        XCTAssertEqual(Graph.step(for: 10), 2)
        XCTAssertEqual(Graph.step(for: 0.6), 0.1, accuracy: 1e-9)
    }

    func testDrawsGraphs() throws {
        func picture(_ graph: Graph) -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let area = CGRect(x: 0, y: 0, width: 300, height: 300)
            return UIGraphicsImageRenderer(bounds: area, format: format).image { _ in graph.draw(in: area) }
        }
        var graph = Graph(formulas: "y = x² − 2\ny = tan x\n\ny = ln x\ny = 2sin 3x")
        XCTAssertEqual(graph.lines.count, 4)
        XCTAssertEqual(graph.unread, [])
        let shot = XCTAttachment(image: picture(graph))
        shot.name = "graph"
        shot.lifetime = .keepAlways
        add(shot)
        let empty = picture(Graph(formulas: ""))
        XCTAssertNotEqual(picture(graph).pngData(), empty.pngData())
        graph.formulas = "abc"
        XCTAssertEqual(graph.unread, ["abc"])
        graph.maxX = graph.minX
        XCTAssertFalse(graph.hasArea)
        // Huge numbers and an empty range must not stop the app.
        _ = picture(graph)
        _ = picture(Graph(formulas: "e^(x^9)\n1/x\n1/0\n-1/0", minX: -900, maxX: 900))
    }

    /// Nothing written may be lost when a sticky note is put on it, moved, folded and taken away.
    func testStickyNotesCarryAndCoverWriting() throws {
        func line(_ y: CGFloat, _ time: Double, from x: CGFloat = 100) -> PKStroke {
            let points = stride(from: x, through: x + 80, by: 5).map { x in
                PKStrokePoint(location: CGPoint(x: x, y: y), timeOffset: 0, size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: 1)
            }
            return PKStroke(ink: PKInk(.pen), path: PKStrokePath(controlPoints: points, creationDate: Date(timeIntervalSinceReferenceDate: time)))
        }
        func rows(_ drawing: PKDrawing?) -> [Int] { (drawing?.strokes ?? []).map { Int($0.renderBounds.midY.rounded()) }.sorted() }
        func text(_ y: CGFloat) -> Formula { Formula(text: "t\(Int(y))", ink: PKDrawing(), origin: CGPoint(x: 120, y: y), fontSize: 14) }
        var card = Card(frame: CGRect(x: 90, y: 90, width: 200, height: 200), color: 0xFAE16B)
        var page = Sheet(
            drawing: PKDrawing(strokes: [line(150, 1), line(500, 2), line(160, 3, from: 20)]),
            formulas: [text(200), text(520)], cards: [card])
        page.lay(card.id)
        // Also what only reaches under it.
        XCTAssertEqual(rows(page.drawing), [500])
        XCTAssertEqual(rows(page.cards[0].inkBelow), [150, 160])
        XCTAssertEqual(page.formulas.map(\.text), ["t520"])
        XCTAssertEqual(page.contents(of: [card.id]).strokes, [])

        page.drawing = page.drawing.appending(PKDrawing(strokes: [line(220, 4)]))
        page.formulas.append(text(240))
        XCTAssertEqual(page.contents(of: [card.id]).strokes, [1])
        XCTAssertEqual(page.contents(of: [card.id]).texts, [page.formulas[1].id])

        page.fold(card.id)
        XCTAssertTrue(page.cards[0].isFolded)
        XCTAssertEqual(page.cards[0].shown.size.width, Card.foldedSize)
        XCTAssertEqual(rows(page.drawing), [150, 160, 500])
        XCTAssertEqual(Set(page.formulas.map(\.text)), ["t200", "t520"])

        // Folded it takes its writing along, also to another page and through a file.
        var note = Note(drawing: page.drawing, formulas: page.formulas, pageCount: 2, cards: page.cards)
        XCTAssertFalse(note.isEmpty(page: 0))
        note = try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(note))
        note.arrangePages([1, 0])
        let top = note.pageFrames[1].minY
        card = try XCTUnwrap(note.cards?.first)
        XCTAssertEqual(card.frame.minY, 90 + top)
        XCTAssertEqual(rows(card.ink), [220 + Int(top)])
        XCTAssertEqual(try note.find("t240").count, 1)

        page = Sheet(drawing: note.drawing, formulas: note.formulas, cards: [card])
        page.fold(card.id)
        XCTAssertEqual(rows(page.drawing), [500, 220].map { $0 + Int(top) }.sorted())
        XCTAssertEqual(Set(page.formulas.map(\.text)), ["t240", "t520"])
        page.remove([card.id])
        XCTAssertEqual(rows(page.drawing), [150, 160, 220, 500].map { $0 + Int(top) })
        XCTAssertEqual(page.formulas.count, 3)
        XCTAssertEqual(page.cards, [])
        // A note from before there were cards.
        XCTAssertNil(try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(Note())).cards)
    }

    func testStickyNotesStayOnTop() throws {
        let note = Card(frame: CGRect(x: 200, y: 200, width: 200, height: 200), color: 0xFAE16B)
        func square(_ x: CGFloat) -> PKStroke {
            let points = [(x, 250), (x + 100, 250), (x + 100, 350), (x, 350), (x, 250)].map { CGPoint(x: $0.0, y: $0.1) }
            return CleanShape(points: points).stroke(with: PKInkingTool(.pen, color: .black, width: 3))
        }
        var page = Sheet(drawing: PKDrawing(strokes: [square(20), square(140), square(250)]), formulas: [], cards: [note])
        XCTAssertFalse(page.tuck([0]), "beside the note")
        XCTAssertFalse(page.tuck([2]), "on the note")
        XCTAssertTrue(page.tuck([1]))
        XCTAssertEqual(page.drawing.strokes.count, 2)
        XCTAssertEqual(page.cards[0].inkBelow?.strokes.count, 1)
        XCTAssertEqual(page.pull(at: CGPoint(x: 20, y: 300), within: 5), [], "was not below it")
        XCTAssertEqual(page.pull(at: CGPoint(x: 140, y: 300), within: 5), [2])
        XCTAssertEqual(page.drawing.strokes.count, 3)
        XCTAssertEqual(page.cards[0].inkBelow?.strokes.count, 0)
        // A picture goes below the note and leaves what is on it.
        page.put(Card(frame: CGRect(x: 100, y: 200, width: 300, height: 300), photo: UUID()))
        XCTAssertEqual(page.cards.last?.id, note.id)
        XCTAssertEqual(page.drawing.strokes.count, 1)

        let text = CGRect(x: 100, y: 250, width: 150, height: 30)
        XCTAssertEqual(notes(over: text, in: [note]), [note.frame])
        XCTAssertEqual(notes(over: text.offsetBy(dx: 120, dy: 0), in: [note]), [], "written on it")
        XCTAssertEqual(notes(over: text.offsetBy(dx: -90, dy: 0), in: [note]), [])
        let area = CGRect(x: 0, y: 50, width: 1000, height: 700)
        XCTAssertEqual(OptionsSide.nearest(to: CGPoint(x: 90, y: 400), in: area), .leading)
        XCTAssertEqual(OptionsSide.nearest(to: CGPoint(x: 900, y: 400), in: area), .trailing)
        XCTAssertEqual(OptionsSide.nearest(to: CGPoint(x: 500, y: 100), in: area), .top)
        XCTAssertEqual(OptionsSide.nearest(to: CGPoint(x: 500, y: 700), in: area), .bottom)
    }

    func testAlignsWithNeighbors() {
        let box = CGRect(x: 104, y: 300, width: 50, height: 40)
        let others = [CGRect(x: 100, y: 0, width: 80, height: 30), CGRect(x: 400, y: 297, width: 60, height: 50)]
        let found = aligned(box, with: others, within: 6)
        XCTAssertEqual(found.shift.x, -4)
        // The middles are nearer than the edges.
        XCTAssertEqual(found.shift.y, 2)
        XCTAssertEqual(found.lines.count, 2)
        XCTAssertEqual(aligned(box, with: others, within: 1).shift, .zero)
        XCTAssertTrue(aligned(box, with: others, within: 1).lines.isEmpty)
    }

    func testPaintsShapesAndTexts() throws {
        let tool = PKInkingTool(.marker, color: UIColor.black.withAlphaComponent(0.4), width: 20)
        let shape = try XCTUnwrap(ShapeKind.hexagon.shapes(at: CGPoint(x: 200, y: 200), size: 100, on: CGSize(width: 400, height: 400)).first)
        let old = shape.stroke(with: tool), new = old.painted(0xE5202B)
        XCTAssertEqual(Color(new.ink.color).hex, 0xE5202B)
        XCTAssertEqual(new.ink.color.cgColor.alpha, 0.4, accuracy: 0.01)
        XCTAssertEqual(new.ink.inkType, .marker)
        // Still a shape, at the same place.
        XCTAssertEqual(PKDrawing(strokes: [new]).shape(at: CGPoint(x: 200, y: 200), within: 5), [0])
        XCTAssertEqual(new.renderBounds.midX, old.renderBounds.midX, accuracy: 1)

        var text = Formula(text: "H₂O", ink: PKDrawing(), origin: .zero, fontSize: 20)
        XCTAssertEqual(text.inkColor, .black)
        text.color = 0x0A5CFF
        text = try JSONDecoder().decode(Formula.self, from: JSONEncoder().encode(text))
        XCTAssertEqual(Color(try XCTUnwrap(text.copy).inkColor).hex, 0x0A5CFF)
    }

    /// The reader shows pages without the margin that the canvas has above them, and gives the same place back.
    func testStartsPagesBelowTheMargin() {
        let canvas = PageCanvas()
        canvas.pageSize = CGSize(width: 1400, height: 4000)
        canvas.contentSize = canvas.pageSize
        canvas.setPages([CGRect(x: 0, y: 0, width: 1400, height: 1980), CGRect(x: 0, y: 2000, width: 1400, height: 1980)], flips: false)
        canvas.frame = CGRect(x: 0, y: 0, width: 1400, height: 800)
        canvas.layoutIfNeeded()
        XCTAssertEqual(canvas.contentOffset.y, -PageCanvas.margin, accuracy: 1)
        XCTAssertEqual(canvas.corner.y, 0, accuracy: 1)
        for (place, offset) in [(0, -PageCanvas.margin), (700, 700), (2000, 2000 - PageCanvas.margin)] as [(CGFloat, CGFloat)] {
            canvas.show(CGPoint(x: 0, y: place), zoom: 1)
            XCTAssertEqual(canvas.contentOffset.y, offset, accuracy: 1)
            XCTAssertEqual(canvas.corner.y, place, accuracy: 1)
        }
    }

    func testKeepsPhotosSmall() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let large = UIGraphicsImageRenderer(size: CGSize(width: 4000, height: 3000), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4000, height: 3000))
        }
        let saved = try Card.savePhoto(try XCTUnwrap(large.jpegData(compressionQuality: 0.5)))
        defer { try? FileManager.default.removeItem(at: Card.photoURL(saved.id)) }
        XCTAssertEqual(saved.size, CGSize(width: 2400, height: 1800))
        let note = Note(pageCount: 1, cards: [Card(frame: CGRect(x: 0, y: 0, width: 400, height: 300), photo: saved.id)])
        let picture = note.capture(CGRect(x: 100, y: 100, width: 10, height: 10))
        var pixel = [UInt8](repeating: 0, count: 4)
        CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
            .draw(try XCTUnwrap(picture.cgImage), in: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertGreaterThan(pixel[0], 200)
        XCTAssertLessThan(pixel[1], 60)
        XCTAssertThrowsError(try Card.savePhoto(Data("no picture".utf8)))
    }

    private func find<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let match = view as? T { return match }
        return view.subviews.lazy.compactMap { self.find(type, in: $0) }.first
    }
}

/// Answers like Google Drive, from memory.
private final class FakeDrive: URLProtocol {
    static var files: [String: (name: String, parent: String, data: Data)] = [:]
    static var uploads = 0

    static func reset() { (files, uploads) = ([:], 0) }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        // URLSession keeps the requests apart, but not on the main thread.
        DispatchQueue.main.async { self.answer() }
    }

    private func answer() {
        let url = request.url!
        let query = Dictionary(
            (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
        let id = url.pathComponents.last!
        var (headers, reply) = ([String: String](), Data())
        func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }
        func sum(_ data: Data) -> String { Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        let sent = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        XCTAssertTrue(request.httpMethod == "PUT" || request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        switch (request.httpMethod!, url.path.hasPrefix("/upload/drive")) {
        case ("GET", _) where query["alt"] == "media":
            reply = Self.files[id]!.data
        case ("GET", _):
            let parent = query["q"]!.contains("in parents") ? query["q"]!.components(separatedBy: "'")[1] : ""
            reply = json(["files": Self.files.filter { $0.value.parent == parent }.map {
                ["id": $0.key, "name": $0.value.name, "md5Checksum": sum($0.value.data)]
            }])
        case ("POST", false):
            Self.files["folder"] = (sent!["name"] as! String, "", Data())
            reply = json(["id": "folder", "name": "folder"])
        case ("POST", true):
            let new = UUID().uuidString
            Self.files[new] = (sent!["name"] as! String, (sent!["parents"] as! [String])[0], Data())
            headers["Location"] = "https://upload.test/" + new
        case ("PATCH", true):
            headers["Location"] = "https://upload.test/" + id
        default:
            Self.files[id]!.data = body
            Self.uploads += 1
        }
        client?.urlProtocol(
            self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)!,
            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply)
        client?.urlProtocolDidFinishLoading(self)
    }

    private lazy var body: Data = {
        guard let stream = request.httpBodyStream else { return request.httpBody ?? Data() }
        stream.open()
        defer { stream.close() }
        var (data, buffer) = (Data(), [UInt8](repeating: 0, count: 65536))
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(contentsOf: buffer[..<count]) }
        return data
    }()
}
