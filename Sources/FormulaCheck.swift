import Foundation

private let elements = Set("""
H He Li Be B C N O F Ne Na Mg Al Si P S Cl Ar K Ca Sc Ti V Cr Mn Fe Co Ni Cu Zn Ga Ge As Se Br Kr \
Rb Sr Y Zr Nb Mo Tc Ru Rh Pd Ag Cd In Sn Sb Te I Xe Cs Ba La Ce Pr Nd Pm Sm Eu Gd Tb Dy Ho Er Tm Yb Lu Hf Ta W Re Os Ir \
Pt Au Hg Tl Pb Bi Po At Rn Fr Ra Ac Th Pa U Np Pu Am Cm Bk Cf Es Fm Md No Lr Rf Db Sg Bh Hs Mt Ds Rg Cn Nh Fl Mc Lv Ts Og
""".split(separator: " ").map(String.init))

/// What looks wrong in the formulas of a converted text. Only for the user to see, the text stays as it was written.
func formulaWarnings(_ text: String) -> [String] {
    let lines = text.components(separatedBy: "\n")
    return lines.enumerated().flatMap { index, line in
        lineWarnings(line).map { lines.count > 1 ? "\(index + 1)번째 줄: \($0)" : $0 }
    }
}

private func lineWarnings(_ line: String) -> [String] {
    var text = line
    for (pattern, replacement) in [
        ("<=>|<->|[⇄⇔]", "⇌"), ("-->|->|⟶", "→"),
        // What is written over an arrow.
        (#"([→←⇌])\[[^\]]*\](?=\s|$)"#, "$1"),
        // States, gases and solids that form, and bonds.
        (#"\s*\((s|l|g|aq)\)|\s*[↑↓]"#, ""), (#"(?<=\S)[=≡–-](?=\S)"#, ""),
        (#"\s*[·•⋅∙]\s*"#, "·"), ("(?<![0-9])½", "1/2")
    ] {
        text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }
    let parts = text.components(separatedBy: CharacterSet(charactersIn: "→←⇌"))
    var unknown = Set<String>()
    var sides: [Side] = []
    for part in parts {
        guard let side = Side(part, unknown: &unknown) else {
            // Other lines can be sentences. Without this an equation would seem to be right.
            return parts.count > 1 ? ["읽을 수 없는 부분이 있어 식을 검사하지 못했습니다."] : []
        }
        sides.append(side)
    }
    if !unknown.isEmpty { return ["없는 원소 기호: \(unknown.sorted().joined(separator: ", "))"] }

    let first = sides[0]
    var uneven = Set<String>()
    for side in sides.dropFirst() {
        for element in Set(first.atoms.keys).union(side.atoms.keys)
        where abs(first.atoms[element, default: 0] - side.atoms[element, default: 0]) > 1e-6 {
            uneven.insert(element)
        }
    }
    var warnings: [String] = []
    if !uneven.isEmpty { warnings.append("양쪽 원자 수가 다릅니다: \(uneven.sorted().joined(separator: ", "))") }
    if sides.contains(where: { abs($0.charge - first.charge) > 1e-6 }) { warnings.append("양쪽 전하의 합이 다릅니다.") }
    return warnings
}

/// The atoms and the charge on one side of an arrow, or nil when it is not only formulas.
// shortcut: no isotopes such as ¹⁴C, because nuclear equations change elements; add them with a check of the masses
private struct Side {
    var atoms: [String: Double] = [:]
    var charge = 0.0

    init?(_ text: String, unknown: inout Set<String>) {
        for species in text.components(separatedBy: "+") {
            var reader = Reader(Array(species.trimmingCharacters(in: .whitespaces)))
            guard let times = reader.coefficient() else { return nil }
            if reader.isElectron {
                reader.position += 1
            } else {
                var part = 1.0
                repeat {
                    guard let group = reader.group() else { return nil }
                    for (element, count) in group {
                        atoms[element, default: 0] += count * times * part
                        if !elements.contains(element) { unknown.insert(element) }
                    }
                    guard reader.take("·") else { break }
                    guard let next = reader.coefficient() else { return nil }
                    part = next
                } while true
            }
            charge += reader.charge() * times
            guard reader.isAtEnd else { return nil }
        }
    }
}

private struct Reader {
    let text: [Character]
    var position = 0

    init(_ text: [Character]) { self.text = text }

    private var next: Character? { position < text.count ? text[position] : nil }
    var isAtEnd: Bool { next == nil }
    var isElectron: Bool { next == "e" && position + 1 < text.count && text[position + 1] == "⁻" }

    mutating func take(_ character: Character) -> Bool {
        guard next == character else { return false }
        position += 1
        return true
    }

    private mutating func digits(_ allowed: String) -> String {
        var found = ""
        while let next, let place = allowed.firstIndex(of: next) {
            found.append(String(allowed.distance(from: allowed.startIndex, to: place) % 10))
            position += 1
        }
        return found
    }

    /// The number before a formula, such as 2, 0.5 or 1/2.
    mutating func coefficient() -> Double? {
        let whole = digits("0123456789")
        guard !whole.isEmpty else { return 1 }
        var number = Double(whole)
        if take(".") {
            number = Double("\(whole).\(digits("0123456789"))")
        } else if take("/") {
            guard let top = number, let bottom = Double(digits("0123456789")), bottom > 0 else { return nil }
            number = top / bottom
        }
        while take(" ") {}
        return number
    }

    /// Atoms up to a closing bracket, a charge or the end.
    mutating func group() -> [String: Double]? {
        var atoms: [String: Double] = [:]
        while let first = next {
            var inner: [String: Double]
            if first.isASCII, first.isUppercase {
                position += 1
                var element = String(first)
                if let second = next, second.isASCII, second.isLowercase {
                    element.append(second)
                    position += 1
                }
                inner = [element: 1]
            } else if first == "(" || first == "[" {
                position += 1
                guard let found = group(), take(first == "(" ? ")" : "]") else { return nil }
                inner = found
            } else {
                break
            }
            // Typed formulas can have plain digits.
            let count = Double(digits("₀₁₂₃₄₅₆₇₈₉0123456789")) ?? 1
            for (element, number) in inner { atoms[element, default: 0] += number * count }
        }
        return atoms.isEmpty ? nil : atoms
    }

    mutating func charge() -> Double {
        let size = Double(digits("⁰¹²³⁴⁵⁶⁷⁸⁹")) ?? 1
        if take("⁺") { return size }
        if take("⁻") { return -size }
        return 0
    }
}
