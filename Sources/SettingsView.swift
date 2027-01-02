import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("provider") private var provider = Provider.claude
    @AppStorage("viaApp") private var viaApp = false
    @AppStorage("fingerDraws") private var fingerDraws = !UIPencilInteraction.prefersPencilOnlyDrawing
    @State private var key = ""
    @State private var saved: Set<Provider> = []
    @State private var error: String?

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("내 Claude·Gemini 앱으로 변환", isOn: $viaApp)
                } header: {
                    Text("변환 방법")
                } footer: {
                    Text("화학식을 변환할 때 씁니다. 문장과 단어는 설정 없이 이 iPad에서 바로 변환합니다.\n" + (viaApp
                        ? "API 키 없이, 로그인해 둔 앱에 필기 이미지를 붙여넣고 답을 복사해 옵니다. 그 계정의 사용량과 약관이 적용됩니다."
                        : "끄면 아래 API 키로 앱 안에서 바로 변환합니다."))
                }
                if !viaApp {
                    Section {
                        Picker("인식 서비스", selection: $provider) {
                            ForEach(Provider.allCases) { service in
                                HStack {
                                    Text(service.name)
                                    Spacer()
                                    if saved.contains(service) {
                                        Text("키 저장됨").foregroundStyle(.secondary)
                                    }
                                }
                                .tag(service)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } header: {
                        Text("인식 서비스")
                    } footer: {
                        Text(provider.notice)
                    }
                    Section {
                        SecureField(saved.contains(provider) ? "바꾸려면 새 키 입력" : provider.keyHint, text: $key)
                            .onSubmit { saveKey() }
                        Button("키 저장") { saveKey() }
                            .disabled(trimmedKey.isEmpty)
                        if saved.contains(provider) {
                            Button("저장된 키 삭제", role: .destructive) {
                                APIKey.delete(for: provider)
                                refresh()
                            }
                        }
                        if let error { Text(error).foregroundStyle(.red) }
                    } header: {
                        Text("\(provider.name) API 키")
                    } footer: {
                        Text("키는 이 iPad의 키체인에만 저장됩니다.")
                    }
                }
                Section {
                    Toggle("손가락으로 필기", isOn: $fingerDraws)
                } header: {
                    Text("필기")
                } footer: {
                    Text("끄면 Apple Pencil로만 필기하고, 한 손가락으로 화면을 움직입니다.")
                }
                BackupSection()
                if !ShapeLog.lines.isEmpty {
                    Section {
                        ForEach(Array(ShapeLog.lines.enumerated()), id: \.offset) { Text($0.element).font(.footnote.monospacedDigit()) }
                    } header: {
                        Text("도형 보정 기록")
                    } footer: {
                        Text("마지막으로 그린 획들입니다. 위가 최근이고, 앱을 끄면 지워집니다.")
                    }
                }
            }
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { refresh() }
            // A key typed for one service must not be saved for another.
            .onChange(of: provider) { key = ""; error = nil }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { if trimmedKey.isEmpty || saveKey() { dismiss() } }
                }
            }
            .interactiveDismissDisabled(!trimmedKey.isEmpty)
        }
    }

    private func refresh() {
        saved = Set(Provider.allCases.filter { APIKey.load(for: $0) != nil })
    }

    @discardableResult
    private func saveKey() -> Bool {
        guard !trimmedKey.isEmpty else { return false }
        do {
            try APIKey.save(trimmedKey, for: provider)
            key = ""
            error = nil
            refresh()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}
