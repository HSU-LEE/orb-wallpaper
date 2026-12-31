import AssistantChat
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    static let size = CGSize(width: 520, height: 540)

    let preferences: Preferences
    let account: ChatGPTAccount
    let library: VoiceLibrary
    let memory: Memory
    let permissions: Permissions
    let tryVoice: () -> Void

    var body: some View {
        TabView {
            AISettings(preferences: preferences, account: account)
                .tabItem { Label("AI", systemImage: "sparkles") }
            VoiceSettings(preferences: preferences, library: library, tryVoice: tryVoice)
                .tabItem { Label("목소리", systemImage: "waveform") }
            AccessSettings(preferences: preferences, permissions: permissions)
                .tabItem { Label("권한", systemImage: "lock.open") }
            MemorySettings(memory: memory)
                .tabItem { Label("기억", systemImage: "brain") }
        }
        .formStyle(.grouped)
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

/// 항목 아래의 작은 설명.
private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

// MARK: AI

private struct AISettings: View {
    @Bindable var preferences: Preferences
    let account: ChatGPTAccount

    @State private var newKey = ""
    @State private var problem: String?
    @State private var startsAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section {
                Picker("답하는 AI", selection: $preferences.provider) {
                    Text("ChatGPT 구독").tag(Preferences.Provider.chatGPT)
                    Text("Claude API 키").tag(Preferences.Provider.claude)
                }
            }
            if preferences.provider == .claude { claude } else { chatGPT }
            Section {
                Toggle("Mac을 켜면 오브도 켜기", isOn: $startsAtLogin)
                    .onChange(of: startsAtLogin) { _, isOn in
                        do {
                            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            startsAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                Note("커튼을 닫아도 오브는 메뉴 막대에서 계속 일합니다. 맞춰 둔 알림을 말로 듣고 싶다면 켜 두세요.")
            }
        }
        .task(id: account.email) { await account.loadModels() }
        .alert("ChatGPT 요금제를 사용합니다", isPresented: showsPlanNotice) {
            Button("확인") { preferences.hasSeenPlanNotice = true }
        } message: {
            Text("오브에게 묻는 것은 ChatGPT 요금제의 사용량에서 차감됩니다. API 요금은 따로 나가지 않습니다.")
        }
    }

    @ViewBuilder private var claude: some View {
        Section {
            if preferences.key == nil {
                SecureField("API 키", text: $newKey, prompt: Text("sk-ant-...")).onSubmit(save)
                HStack {
                    Link("키 만들기", destination: URL(string: "https://platform.claude.com/settings/keys")!)
                    Spacer()
                    Button("저장", action: save).disabled(trimmedKey.isEmpty)
                }
            } else {
                LabeledContent("API 키") {
                    Text("키체인에 저장됨")
                    Button("지우기", role: .destructive) { problem = preferences.deleteKey() }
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
            Note("한도에 닿으면 새 질문을 보내지 않습니다. 정확한 금액은 Claude Console에서 확인하세요.")
        }
    }

    @ViewBuilder private var chatGPT: some View {
        Section {
            if let email = account.email {
                LabeledContent("계정") {
                    Text(email)
                    Button("로그아웃", action: account.signOut)
                }
                Picker("모델", selection: $preferences.chatGPTModel) {
                    Text("자동").tag("")
                    ForEach(account.models, id: \.id) { Text($0.name).tag($0.id) }
                }
                HStack {
                    Note("ChatGPT 요금제를 사용하는 중")
                    Spacer()
                    Link("사용량 관리", destination: URL(string: "https://chatgpt.com/settings/usage")!)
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
                Note("브라우저에서 ChatGPT에 로그인하면 구독 중인 요금제로 오브를 쓸 수 있습니다.")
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

// MARK: 목소리

private struct VoiceSettings: View {
    @Bindable var preferences: Preferences
    let library: VoiceLibrary
    let tryVoice: () -> Void

    var body: some View {
        Form {
            Section {
                Toggle("사람 같은 목소리", isOn: $preferences.usesNaturalVoice)
                    .onChange(of: preferences.usesNaturalVoice) { _, isOn in if isOn { library.download() } }
                if preferences.usesNaturalVoice {
                    switch library.state {
                    case .ready:
                        HStack {
                            Picker("목소리", selection: $preferences.voice) {
                                ForEach(VoiceLibrary.voices, id: \.self) { Text(VoiceLibrary.title(of: $0)).tag($0) }
                            }
                            Button("들어 보기", action: tryVoice)
                        }
                    case .downloading(let share):
                        ProgressView(value: share) { Text("목소리를 내려받는 중 \(Int(share * 100))%") }
                    case .missing:
                        Button("목소리 내려받기 (400MB)", action: library.download)
                    case .failed(let reason):
                        Text(reason).foregroundStyle(.red)
                        Button("다시 받기", action: library.download)
                    }
                }
                Note("Supertone의 Supertonic 3으로 만든 합성 음성입니다. 이 Mac 안에서 만들어지며 읽는 말이 밖으로 나가지 않습니다.")
            }
            Section {
                Toggle("글로 물어도 답을 읽어 주기", isOn: $preferences.readsTypedAnswers)
                Picker("내가 말할 언어", selection: $preferences.speechLanguage) {
                    Text("Mac의 언어").tag("")
                    Text("한국어").tag("ko-KR")
                    Text("English").tag("en-US")
                    Text("日本語").tag("ja-JP")
                }
                Note("마이크는 말하는 동안에만 켜집니다. 말한 소리는 되도록 이 Mac 안에서 글로 바꾸고, 그럴 수 없는 언어는 Apple 서버로 보냅니다.")
            }
        }
    }
}

// MARK: 권한

private struct AccessSettings: View {
    @Bindable var preferences: Preferences
    let permissions: Permissions
    @State private var isConfirming = false

    var body: some View {
        Form {
            Section {
                Toggle("전체 권한", isOn: Binding(
                    get: { preferences.hasFullAccess },
                    set: { if $0 { isConfirming = true } else { preferences.hasFullAccess = false } }
                ))
                Note("""
                    켜면 파일 읽기와 쓰기, 명령 실행, 일정 추가, 카메라, 화면 보기를 묻지 않고 바로 합니다. \
                    끄면 할 때마다 허락을 받습니다. 하던 일은 언제든 ■로 멈출 수 있습니다.
                    """)
            }
            Section {
                ForEach(Permissions.Kind.allCases) { kind in
                    let isGranted = permissions.granted.contains(kind)
                    LabeledContent {
                        if isGranted {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("허용됨")
                        } else {
                            Button("설정 열기") { permissions.openSettings(for: kind) }
                        }
                    } label: {
                        Label(kind.title, systemImage: kind.symbol)
                    }
                }
            } header: {
                HStack {
                    Text("macOS 권한")
                    Spacer()
                    Button("한 번에 요청", action: permissions.askForAll).disabled(permissions.isAsking)
                }
            }
            Section {
                Note("""
                    질문, 그 대화의 앞부분, 답을 위해 본 일정, 파일, 화면, 사진은 고른 AI 회사(OpenAI 또는 Anthropic)로 전송됩니다. \
                    Claude Opus 5.6을 쓰려면 Anthropic이 데이터를 30일 동안 보관해야 합니다. 대화와 사진은 이 Mac에 저장하지 않습니다.
                    """)
            }
        }
        .task {
            // 시스템 설정에서 바꾸고 돌아오면 바로 보이게 한다.
            while !Task.isCancelled {
                await permissions.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .alert("전체 권한을 켤까요?", isPresented: $isConfirming) {
            Button("켜기", role: .destructive) { preferences.hasFullAccess = true }
            Button("취소", role: .cancel) {}
        } message: {
            Text("""
                오브가 묻지 않고 파일을 바꾸고 명령을 실행합니다. AI가 잘못 알아듣거나, 읽은 웹페이지와 파일에 숨은 지시에 속으면 \
                자료를 잃거나 밖으로 내보낼 수 있습니다. 중요한 자료는 백업해 두세요.
                """)
        }
    }
}

// MARK: 기억

private struct MemorySettings: View {
    let memory: Memory

    var body: some View {
        Form {
            Section {
                if memory.facts.isEmpty {
                    Note("아직 기억한 것이 없습니다. \"내 이름은 민수야, 기억해 줘\"처럼 말해 보세요.")
                }
                ForEach(memory.facts, id: \.self) { fact in
                    HStack {
                        Text(fact)
                        Spacer()
                        Button("지우기", systemImage: "trash") { _ = memory.remove(fact) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
            } footer: {
                Note("기억은 이 Mac에만 저장되고, 대화를 시작할 때 고른 AI에게 함께 전달됩니다.")
            }
        }
    }
}
