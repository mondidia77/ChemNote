import SwiftUI

/// Handwriting to be read by another app, in which the user is signed in with their own account.
struct Handoff: Identifiable {
    let id = UUID()
    let area: CGRect
    let isStructure: Bool
    let handwriting: Data
    var strokes: [Date]?
    /// The handwriting below the instructions, so that a single picture is enough.
    let image: Data

    init(png: Data, area: CGRect, isStructure: Bool = false) {
        self.area = area
        self.isStructure = isStructure
        handwriting = png
        let ink = UIImage(data: png) ?? UIImage()
        let structure = """
        선 아래의 손으로 그린 구조식을 SMILES로 옮겨 주세요. 꼭짓점과 선의 끝은 탄소입니다.
        틀린 곳도 고치지 말고, 설명 없이 SMILES만 코드 블록 하나로 답해 주세요.
        읽을 수 없으면 추측하지 말고 빈 코드 블록으로 답해 주세요.
        """
        let words = """
        선 아래의 손글씨를 쓴 그대로 텍스트로 옮겨 주세요. 한국어, 영어, 화학식이 있을 수 있습니다.
        틀린 곳도 고치지 말고, 설명 없이 결과만 코드 블록 하나로 답해 주세요.
        LaTeX 대신 유니코드 첨자를 쓰세요. 예: H₂SO₄, Fe³⁺, 2H₂ + O₂ → 2H₂O
        """
        let text = (isStructure ? structure : words) as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 34), .foregroundColor: UIColor.black]
        let page = CGSize(width: max(ink.size.width, 1600), height: ink.size.height + 260)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        image = UIGraphicsImageRenderer(size: page, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: page))
            text.draw(in: CGRect(x: 40, y: 30, width: page.width - 80, height: 190), withAttributes: attributes)
            UIColor.black.setFill()
            context.fill(CGRect(x: 40, y: 230, width: page.width - 80, height: 3))
            ink.draw(at: CGPoint(x: 0, y: 260))
        }
    }

    /// The copied answer without the marks of a code block.
    static func clean(_ answer: String) -> String {
        answer.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct HandoffView: View {
    let handoff: Handoff
    let onText: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var isCopied = false

    /// Opens the app when it is installed, otherwise the website.
    private let services = [("Claude", "https://claude.ai/new"), ("Gemini", "https://gemini.google.com/app")]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(services, id: \.0) { name, address in
                        Button("이미지 복사하고 \(name) 열기", systemImage: "arrow.up.forward.app") {
                            UIPasteboard.general.setData(handoff.image, forPasteboardType: "public.png")
                            isCopied = true
                            openURL(URL(string: address)!)
                        }
                    }
                    if let file {
                        ShareLink("다른 앱으로 공유", item: file)
                    }
                } header: {
                    Text("1. 필기 보내기")
                } footer: {
                    Text(isCopied
                        ? "복사했습니다. 열린 앱의 입력창을 길게 눌러 붙여넣고 보내세요."
                        : "열린 앱의 입력창에 이미지를 붙여넣고 보내세요. 변환할 내용은 이미지 안에 적혀 있습니다.")
                }
                Section {
                    PasteButton(payloadType: String.self) { answers in
                        let text = Handoff.clean(answers.first ?? "")
                        Task { @MainActor in
                            guard !text.isEmpty else { return }
                            onText(text)
                            dismiss()
                        }
                    }
                } header: {
                    Text("2. 결과 가져오기")
                } footer: {
                    Text("답을 복사한 다음 이 화면으로 돌아와 누르세요.")
                }
                Section("보낼 이미지") {
                    if let image = UIImage(data: handoff.image) {
                        Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("보낼 이미지")
                    }
                }
            }
            .navigationTitle("내 앱으로 변환")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
            }
            .interactiveDismissDisabled()
        }
    }

    private var file: URL? {
        let file = URL.temporaryDirectory.appending(path: "ChemNote-\(handoff.id.uuidString).png")
        if !FileManager.default.fileExists(atPath: file.path) {
            guard (try? handoff.image.write(to: file)) != nil else { return nil }
        }
        return file
    }
}
