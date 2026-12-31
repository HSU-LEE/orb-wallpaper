import AssistantChat
import OrbCore
import SwiftUI

@main
struct OrbWallpaperApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra("오브", systemImage: "circle.hexagongrid.fill") {
            OrbMenu(model: delegate.model, app: delegate)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = OrbModel()
    let preferences = makePreferences()
    let account = makeAccount()
    let library = VoiceLibrary()
    let permissions = Permissions()
    private let notifier = Notifier()
    private(set) lazy var memory = Memory(defaults: preferences.defaults)
    private(set) lazy var reminders = Reminders(defaults: preferences.defaults, notifier: notifier)
    private(set) lazy var assistant = makeAssistant()

    private var hotKey: HotKey?
    private(set) lazy var curtain: CurtainWindow = {
        let status = CurtainWindow.Status()
        return CurtainWindow(status: status, content: OrbView(
            model: model, assistant: assistant, status: status,
            openSettings: { [weak self] in self?.openSettings() }
        ))
    }()
    private lazy var handle = CurtainHandle(assistant: assistant, curtain: curtain)
    private lazy var settingsWindow: NSWindow = {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(
            preferences: preferences, account: account, library: library, memory: memory, permissions: permissions,
            tryVoice: { [weak self] in self?.assistant.tryVoice() }
        )))
        window.title = "오브 설정"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.setContentSize(SettingsView.size)
        window.center()
        return window
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        placeWindows()
        handle.orderFrontRegardless()
        curtain.onSettle = { [handle] isOpen in
            // 커튼이 내려와 있는 동안에는 손잡이가 그 뒤에 있을 필요가 없다.
            if isOpen { handle.orderOut(nil) } else { handle.orderFrontRegardless() }
        }

        NotificationCenter.default.addObserver(
            self, selector: #selector(placeWindows),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )

        curtain.onDismiss = { [assistant] in assistant.curtainClosed() }
        // 닫아 둔 동안 끝난 일은 알림으로 알린다. 말로 물었으면 목소리로도 들린다.
        assistant.onFinish = { [curtain, notifier] question, result in
            if !curtain.isShown { notifier.show(title: question, body: result) }
        }
        notifier.onOpen = { [curtain] in curtain.summon() }
        reminders.onDue = { [assistant] in assistant.announce($0.text) }
        assistant.onApproval = { [curtain] in curtain.summon() }

        hotKey = HotKey(HotKey.Actions(
            tap: { [weak self] in self?.askOrSetUp() },
            holdBegan: { [weak self] in self?.listenOrSetUp() },
            holdEnded: { [weak self] in self?.assistant.finishListening() }
        ))
        if hotKey == nil { NSLog("단축키 \(HotKey.title)를 다른 앱이 쓰고 있어 등록하지 못했습니다.") }

        #if DEBUG
        if Rehearsal.isOn { return Rehearsal.run(on: self) }
        #endif
        // 처음 켰을 때 AI를 고를 곳과 개인정보 안내를 보여 준다.
        if !isReady { openSettings() }
        if preferences.usesNaturalVoice { library.download() }
    }

    /// 커튼을 앱 창들 앞으로 내려 입력받는다. 이미 나와 있으면 돌려보낸다. 아직 AI를 정하지 않았으면 설정부터 연다.
    func askOrSetUp() {
        if isReady { curtain.toggleSummon() } else { openSettings() }
    }

    /// 단축키를 누르고 있는 동안 말을 듣는다.
    private func listenOrSetUp() {
        guard isReady else { return openSettings() }
        curtain.summon()
        assistant.startListening()
    }

    func openSettings() {
        NSApp.activate()
        settingsWindow.makeKeyAndOrderFront(nil)
    }

    /// 해상도가 바뀌거나 모니터를 꽂고 뺐을 때.
    @objc private func placeWindows() {
        // screens의 첫 번째가 메뉴 막대가 있는 주 모니터다. NSScreen.main은 지금 쓰는 창에 따라 바뀐다.
        guard let screen = NSScreen.screens.first else { return }
        curtain.place(on: screen)
        handle.place(on: screen)
    }

    /// 고른 AI를 바로 쓸 수 있는지.
    private var isReady: Bool {
        switch preferences.provider {
        case .claude: preferences.key != nil
        case .chatGPT: account.email != nil
        }
    }

    private func connect() throws(ChatError) -> Assistant.Connection {
        switch preferences.provider {
        case .claude:
            guard let key = preferences.key else { throw .noKey }
            let service = ClaudeService(model: preferences.model)
            return .init(service: service, transport: ClaudeTransport(key: key, service: service), isMetered: true)
        case .chatGPT:
            guard account.email != nil else { throw .signedOut }
            let known = account.models.map(\.id)
            let wanted = preferences.chatGPTModel.isEmpty ? ChatGPTService.defaultModel : preferences.chatGPTModel
            // 계정에서 못 쓰는 모델이면 쓸 수 있는 첫 모델로 한다.
            let service = ChatGPTService(model: known.contains(wanted) ? wanted : known.first ?? wanted)
            return .init(service: service, transport: ChatGPTTransport(account: account, service: service), isMetered: false)
        }
    }

    private static func makeAccount() -> ChatGPTAccount {
        #if DEBUG
        if Rehearsal.isOn { return Rehearsal.account() }
        #endif
        return ChatGPTAccount()
    }

    fileprivate var isWorking: Bool { assistant.isBusy }

    private static func makePreferences() -> Preferences {
        #if DEBUG
        if Rehearsal.isOn { return Rehearsal.preferences() }
        #endif
        return Preferences()
    }

    private func makeAssistant() -> Assistant {
        let tools = DeskTools(preferences: preferences, reminders: reminders, memory: memory)
        let speaker = Speaker(library: library, preferences: preferences)
        #if DEBUG
        if Rehearsal.isOn { return Rehearsal.assistant(preferences, tools, memory, speaker, connect: connect) }
        #endif
        return Assistant(preferences: preferences, tools: tools, memory: memory, speaker: speaker, connect: connect)
    }
}

private struct OrbMenu: View {
    @Bindable var model: OrbModel
    let app: AppDelegate

    var body: some View {
        Button("물어보기 (\(HotKey.title))", action: app.askOrSetUp)
        Text("\(HotKey.title)를 누르고 있으면 말로 물어볼 수 있습니다")
        if app.isWorking { Button("하던 일 멈추기", action: app.assistant.stop) }
        Button("설정...", action: app.openSettings)
        Divider()
        Picker("상태 미리 보기", selection: $model.preview) {
            Text("끄기").tag(OrbState?.none)
            ForEach(OrbState.allCases, id: \.self) { Text($0.title).tag(OrbState?.some($0)) }
        }
        Divider()
        Button("오브 종료") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

extension OrbState {
    var title: String {
        switch self {
        case .idle: "대기"
        case .listening: "듣는 중"
        case .thinking: "생각 중"
        case .working: "작업 중"
        case .speaking: "말하는 중"
        case .needsApproval: "허락 필요"
        case .error: "오류"
        }
    }
}
