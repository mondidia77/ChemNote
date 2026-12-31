import UIKit
import Vision

/// What an atom can become. Values are SMILES that begin with the atom that gets the bond.
enum AtomLabel {
    static let elements = ["C", "N", "O", "S", "P", "B", "Si", "H"]
    static let groups = [
        ("F", "F"), ("Cl", "Cl"), ("Br", "Br"), ("I", "I"), ("CH₃", "C"), ("C₂H₅", "CC"), ("OH", "O"), ("OCH₃", "OC"), ("NH₂", "N"),
        ("NO₂", "[N+](=O)[O-]"), ("CN", "C#N"), ("CHO", "C=O"), ("COOH", "C(=O)O"), ("CF₃", "C(F)(F)F"), ("C₆H₅", "c1ccccc1")
    ]

    /// The change for a label that was read, by its name for the chemistry library.
    static func change(for guess: String) -> (name: String, value: String)? {
        let text = guess.uppercased().filter { !$0.isWhitespace }
        // The label was shown twice. A small number is often read as a comma or left out in one of the two.
        let letters = String(text.compactMap { character -> Character? in
            switch character {
            case "0", "Q", "°", "•": "O"
            case "1", "L", "|", "!", "/": "I"
            case "5", "$": "S"
            case "8": "B"
            case "6": "6"
            case _ where character.isASCII && character.isLetter && character != "Z": character
            default: nil
            }
        })
        let half = String(letters.prefix(letters.count / 2))
        guard !half.isEmpty, half + half == letters else { return nil }
        // Without a number it is the NH of a ring.
        if half == "NH", text.allSatisfy(\.isLetter) { return ("element", "N") }
        if let element = ["C", "N", "O", "S", "P", "B", "SI"].first(where: { $0 == half }) {
            return ("element", element == "SI" ? "Si" : element)
        }
        let names = [
            "F": "F", "CI": "Cl", "BR": "Br", "I": "I", "CH": "CH₃", "HC": "CH₃", "ME": "CH₃", "CHS": "C₂H₅", "ET": "C₂H₅", "OH": "OH",
            "HO": "OH", "OCH": "OCH₃", "HCO": "OCH₃", "OME": "OCH₃", "MEO": "OCH₃", "NH": "NH₂", "HN": "NH₂", "NO": "NO₂", "ON": "NO₂",
            "CN": "CN", "NC": "CN", "CHO": "CHO", "OHC": "CHO", "COOH": "COOH", "HOOC": "COOH", "COH": "COOH", "CF": "CF₃", "FC": "CF₃",
            "C6HS": "C₆H₅", "PH": "C₆H₅"
        ]
        return groups.first { $0.0 == names[half] }.map { ("group", $0.1) }
    }

    /// Reads one label on the device in a few hundredths of a second.
    static func change(for strokes: [[CGPoint]]) -> (name: String, value: String)? {
        guard let image = picture(of: strokes) else { return nil }
        let request = VNRecognizeTextRequest()
        // The accurate level found nothing in single letters.
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        try? VNImageRequestHandler(cgImage: image).perform([request])
        guard let line = request.results?.first, request.results?.count == 1 else { return nil }
        return line.topCandidates(10).lazy.compactMap { change(for: $0.string) }.first
    }

    /// The label twice in a row, because letters on their own are often not noticed.
    private static func picture(of strokes: [[CGPoint]]) -> CGImage? {
        let points = strokes.joined()
        guard let left = points.map(\.x).min(), let right = points.map(\.x).max(),
              let top = points.map(\.y).min(), let bottom = points.map(\.y).max() else { return nil }
        let (scale, margin) = (96 / max(bottom - top, (right - left) / 4, 1), CGFloat(60))
        let step = (right - left) * scale + 40
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 2 * step - 40 + 2 * margin, height: (bottom - top) * scale + 2 * margin)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setStroke()
            for start in [margin, margin + step] {
                for stroke in strokes {
                    let line = UIBezierPath()
                    (line.lineWidth, line.lineCapStyle, line.lineJoinStyle) = (8, .round, .round)
                    for (index, point) in stroke.enumerated() {
                        let place = CGPoint(x: (point.x - left) * scale + start, y: (point.y - top) * scale + margin)
                        if index == 0 { line.move(to: place) } else { line.addLine(to: place) }
                    }
                    line.stroke()
                }
            }
        }.cgImage
    }
}
