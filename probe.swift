import AppKit
import Vision
// Block letters as strokes in a box of 1 x 1.4, y down.
func arc(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ a: Double, _ b: Double) -> [(Double, Double)] {
    (0...16).map { let t = (a + (b - a) * Double($0) / 16) * .pi / 180; return (x + rx * cos(t), y + ry * sin(t)) }
}
let glyphs: [Character: [[(Double, Double)]]] = [
    "C": [arc(0.55, 0.7, 0.5, 0.7, -50, -310)], "O": [arc(0.5, 0.7, 0.5, 0.7, -90, -450)],
    "N": [[(0, 1.4), (0, 0), (0.9, 1.4), (0.9, 0)]], "S": [arc(0.5, 0.36, 0.4, 0.36, -30, -270) + arc(0.5, 1.05, 0.42, 0.35, -90, 150)],
    "P": [[(0, 0), (0, 1.4)], [(0, 0)] + arc(0.4, 0.36, 0.42, 0.36, -90, 90) + [(0, 0.72)]],
    "F": [[(0, 0), (0, 1.4)], [(0, 0), (0.8, 0)], [(0, 0.65), (0.6, 0.65)]],
    "l": [[(0.1, -0.1), (0.1, 1.4)]], "I": [[(0.3, 0), (0.3, 1.4)], [(0, 0), (0.6, 0)], [(0, 1.4), (0.6, 1.4)]],
    "B": [[(0, 0), (0, 1.4)], [(0, 0)] + arc(0.4, 0.34, 0.38, 0.34, -90, 90) + [(0, 0.68)] + arc(0.4, 1.04, 0.45, 0.36, -90, 90) + [(0, 1.4)]],
    "r": [[(0, 0.6), (0, 1.4)], [(0, 0.9)] + arc(0.3, 0.85, 0.3, 0.22, -180, -40)],
    "i": [[(0.1, 0.6), (0.1, 1.4)], [(0.1, 0.25), (0.12, 0.3)]],
    "H": [[(0, 0), (0, 1.4)], [(0.85, 0), (0.85, 1.4)], [(0, 0.7), (0.85, 0.7)]],
    "2": [arc(0.3, 0.95, 0.28, 0.2, -170, 20) + [(0, 1.6), (0.6, 1.6)]],
    "3": [arc(0.25, 0.95, 0.27, 0.18, -160, 80) + arc(0.25, 1.33, 0.3, 0.22, -90, 150)],
]
struct Rand { var s: UInt64; mutating func next(_ r: Double) -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return (Double(s >> 33) / Double(1 << 31) * 2 - 1) * r } }
func strokes(_ word: String, _ seed: UInt64) -> [[CGPoint]] {
    var r = Rand(s: seed &* 7919 &+ 13); var x = 0.0; var out: [[CGPoint]] = []
    let slant = r.next(0.18)
    for c in word {
        let g = glyphs[c]!; let w = g.flatMap { $0 }.map(\.0).max()!; let (sx, sy, dy) = (1 + r.next(0.15), 1 + r.next(0.12), r.next(0.08))
        for s in g { let (ox, oy) = (r.next(0.05), r.next(0.05)); out.append(s.map { p in
            let y = p.1 * sy + dy + oy + r.next(0.012); return CGPoint(x: (x + p.0 * sx + ox + r.next(0.012) - (y - 0.7) * slant) * 40, y: y * 40) }) }
        x += w * sx + 0.3 + r.next(0.08)
    }
    return out
}
func picture(_ ink: [[CGPoint]], _ copies: Int) -> CGImage {
    let all = ink.flatMap { $0 }; let (x0, x1, y0, y1) = (all.map(\.x).min()!, all.map(\.x).max()!, all.map(\.y).min()!, all.map(\.y).max()!)
    let k = 96 / max(y1 - y0, (x1 - x0) / 4, 1), m = 60.0, step = (x1 - x0) * k + 40
    let w = Int(step * Double(copies) - 40 + 2 * m), h = Int((y1 - y0) * k + 2 * m)
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); c.setStrokeColor(.black); c.setLineWidth(8); c.setLineCap(.round); c.setLineJoin(.round)
    for n in 0..<copies { for s in ink {
        c.addLines(between: s.map { CGPoint(x: ($0.x - x0) * k + m + step * Double(n), y: Double(h) - (($0.y - y0) * k + m)) }); c.strokePath() } }
    return c.makeImage()!
}
func guesses(_ image: CGImage, _ level: VNRequestTextRecognitionLevel, _ lang: [String]) -> [String] {
    let q = VNRecognizeTextRequest(); q.recognitionLevel = level; q.usesLanguageCorrection = false; q.recognitionLanguages = lang
    try? VNImageRequestHandler(cgImage: image).perform([q])
    return (q.results ?? []).count == 1 ? q.results![0].topCandidates(10).map(\.string) : (q.results ?? []).map { $0.topCandidates(1)[0].string + "|" }
}
func canon(_ t: String) -> String {
    String(t.uppercased().compactMap { c -> Character? in
        switch c { case "0", "Ο", "О", "°": "O"; case "1", "L", "|", "!", "/": "I"; case "5", "$": "S"; case "8": "B"; case "Z", "₂": "2"; case "₃": "3"; case " ", ".", ",", "-", "'": nil; default: c } })
}
let labels = ["C", "N", "O", "S", "P", "F", "Cl", "Br", "I", "B", "Si", "H", "CH3", "OH", "OCH3", "NH2", "NO2", "CN", "CHO", "COOH", "CF3"]
for level in [VNRequestTextRecognitionLevel.accurate, .fast] { for copies in [1, 2, 3] {
    var good = 0, wrong = 0, total = 0; var notes: [String] = []
    let start = Date()
    for l in labels { var ok = 0; var bad: [String] = []
        for seed in 1...8 {
            let g = guesses(picture(strokes(l, UInt64(seed)), copies), level, ["en-US"]); total += 1
            let keys = labels.map { String(repeating: canon($0), count: copies) }
            if let hit = g.lazy.compactMap({ keys.firstIndex(of: canon($0)) }).first { if labels[hit] == l { ok += 1; good += 1 } else { wrong += 1; bad.append("=\(labels[hit])") } } else { bad.append(g.prefix(3).joined(separator: "/")) }
        }
        notes.append("\(l) \(ok)/8 \(Set(bad).sorted())")
    }
    print("LEVEL \(level.rawValue) x\(copies): \(good)/\(total), wrong \(wrong), \(Date().timeIntervalSince(start) / Double(total)) s each"); notes.forEach { print("   ", $0) }
} }
