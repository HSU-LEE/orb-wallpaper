import AssistantChat
import SwiftUI

struct SettingsView: View {
    static let size = CGSize(width: 480, height: 600)

    @Bindable var preferences: Preferences
    let account: ChatGPTAccount

    @State private var newKey = ""
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                Picker("답하는 AI", selection: $preferences.provider) {
                    Text("ChatGPT (구독 계정)").tag(Preferences.Provider.chatGPT)
                    Text("Claude (API 키)").tag(Preferences.Provider.claude)
                }
            }

            if preferences.provider == .claude { claude } else { chatGPT }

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

            Section("개인정보") {
                Text("""
                    마이크는 단축키나 마이크 단추로 말하는 동안에만 켜집니다. 말한 소리는 되도록 이 Mac 안에서 \
                    글로 바꾸고, 그럴 수 없는 언어는 Apple 서버로 보냅니다.

                    질문과 그 대화의 앞부분, 답을 위해 찾아본 일정과 파일 이름은 고른 AI 회사(Anthropic 또는 OpenAI)로 \
                    전송됩니다. Claude Opus 5.6을 쓰려면 Anthropic이 데이터를 30일 동안 보관해야 합니다.

                    대화 내용은 이 Mac에 저장하지 않으며, 앱을 끄거나 새 대화를 시작하면 사라집니다.
                    """)
                    .font(.callout)
            }
        }
        .formStyle(.grouped)
        .frame(width: Self.size.width, height: Self.size.height)
        .task(id: account.email) { await account.loadModels() }
        .alert("ChatGPT 요금제를 사용합니다", isPresented: showsPlanNotice) {
            Button("확인") { preferences.hasSeenPlanNotice = true }
        } message: {
            Text("오브에게 묻는 것은 ChatGPT 요금제의 사용량에서 차감됩니다. API 요금은 따로 나가지 않습니다.")
        }
    }

    @ViewBuilder private var claude: some View {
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
                Picker("모델", selection: $preferences.model) {
                    ForEach(ClaudeModel.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            if let problem { Text(problem).foregroundStyle(.red) }
        }
        Section("비용") {
            LabeledContent("이번 달 사용액 (어림)", value: Spending.text(preferences.spentThisMonth))
            TextField("이번 달 한도 (달러)", value: $preferences.monthlyLimit, format: .number)
            Text("한도에 닿으면 새 질문을 보내지 않습니다. 정확한 금액은 Claude Console에서 확인하세요.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var chatGPT: some View {
        Section("ChatGPT 계정") {
            if let email = account.email {
                HStack {
                    Label(email, systemImage: "checkmark.circle.fill")
                    Spacer()
                    Button("로그아웃", role: .destructive, action: account.signOut)
                }
                HStack {
                    Text("ChatGPT 요금제를 사용하는 중")
                    Spacer()
                    Link("사용량 관리", destination: URL(string: "https://chatgpt.com/settings/usage")!)
                }
                Picker("모델", selection: $preferences.chatGPTModel) {
                    Text("자동").tag("")
                    ForEach(account.models, id: \.id) { Text($0.name).tag($0.id) }
                }
            } else if account.isSigningIn {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("브라우저에서 로그인해 주세요")
                    Spacer()
                    Button("취소", action: account.cancelSignIn)
                }
            } else {
                Button(action: account.signIn) {
                    Text("Continue with ChatGPT")
                        .fontWeight(.medium)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(.black, in: .rect(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                Text("브라우저에서 ChatGPT에 로그인하면 구독 중인 요금제로 오브를 쓸 수 있습니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let problem = account.problem { Text(problem).foregroundStyle(.red) }
        }
    }

    private var showsPlanNotice: Binding<Bool> {
        Binding(
            get: { preferences.provider == .chatGPT && account.email != nil && !preferences.hasSeenPlanNotice },
            set: { if !$0 { preferences.hasSeenPlanNotice = true } }
        )
    }

    private var trimmedKey: String { newKey.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard !trimmedKey.isEmpty else { return }
        problem = preferences.saveKey(trimmedKey)
        if problem == nil { newKey = "" }
    }
}
