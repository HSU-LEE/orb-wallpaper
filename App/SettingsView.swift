import AssistantChat
import SwiftUI

struct SettingsView: View {
    static let size = CGSize(width: 460, height: 700)

    @Bindable var preferences: Preferences

    @State private var newKey = ""
    @State private var problem: String?

    var body: some View {
        Form {
            Section("Claude API 키") {
                if preferences.key == nil {
                    SecureField("API 키", text: $newKey, prompt: Text("sk-ant-..."))
                        .onSubmit(save)
                    HStack {
                        Link("키 만들기", destination: URL(string: "https://platform.claude.com/settings/keys")!)
                        Spacer()
                        Button("저장", action: save).disabled(trimmedKey.isEmpty)
                    }
                } else {
                    HStack {
                        Label("키체인에 저장됨", systemImage: "checkmark.circle.fill")
                        Spacer()
                        Button("키 지우기", role: .destructive) { problem = preferences.deleteKey() }
                    }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
            }

            Section("답변") {
                Picker("모델", selection: $preferences.model) {
                    ForEach(ClaudeModel.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }

            Section("음성") {
                Picker("말할 언어", selection: $preferences.speechLanguage) {
                    Text("Mac의 언어").tag("")
                    Text("한국어").tag("ko-KR")
                    Text("English").tag("en-US")
                    Text("日本語").tag("ja-JP")
                }
                Toggle("글로 물어도 답을 읽어 주기", isOn: $preferences.readsTypedAnswers)
                Text("더 자연스러운 목소리는 시스템 설정 > 손쉬운 사용의 음성 목록에서 내려받을 수 있습니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("비용") {
                LabeledContent("이번 달 사용액 (어림)", value: Spending.text(preferences.spentThisMonth))
                TextField("이번 달 한도 (달러)", value: $preferences.monthlyLimit, format: .number)
                Text("한도에 닿으면 새 질문을 보내지 않습니다. 정확한 금액은 Claude Console에서 확인하세요.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("개인정보") {
                Text("""
                    마이크는 단축키나 마이크 단추로 말하는 동안에만 켜집니다. 말한 소리는 되도록 이 Mac 안에서 \
                    글로 바꾸고, 그럴 수 없는 언어는 Apple 서버로 보냅니다.

                    질문과 그 대화의 앞부분은 답변을 받기 위해 Anthropic으로 전송됩니다. \
                    Opus 5.6을 쓰려면 Anthropic이 데이터를 30일 동안 보관해야 합니다. \
                    대화 내용은 이 Mac에 저장하지 않으며, 앱을 끄거나 새 대화를 시작하면 사라집니다.
                    """)
                    .font(.callout)
            }
        }
        .formStyle(.grouped)
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private var trimmedKey: String { newKey.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard !trimmedKey.isEmpty else { return }
        problem = preferences.saveKey(trimmedKey)
        if problem == nil { newKey = "" }
    }
}
