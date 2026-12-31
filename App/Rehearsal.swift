#if DEBUG
import AppKit
import AssistantChat
import OrbCore

/// 자동 화면 확인용 실행 방법. 배포용 빌드에는 들어가지 않는다.
///
/// - `-OrbPreview thinking`: 상태 하나를 미리 보기로 띄운다.
/// - `-OrbRehearse reply`: 질문을 하나 보내고 준비된 답변을 받는다. 네트워크를 쓰지 않는다.
/// - `-OrbRehearse wait`: 준비된 답변으로 이어 두고, 직접 누르고 입력하기를 기다린다.
/// - `-OrbRehearse microphone`: 진짜 마이크로 듣기 시작한다. 권한을 묻는 창이 뜬다.
/// - `-OrbRehearse badkey`: 틀린 키로 진짜 API에 물어 오류 화면을 띄운다.
/// - `-OrbRehearse tools`: 앱 열기, 파일 찾기, 일정 추가를 차례로 부탁받는다.
/// - `-OrbRehearse signin`: ChatGPT 로그인을 시작하고 브라우저로 열 주소를 찍는다.
/// - `-OrbRehearse settings`: 설정 창을 띄운다.
@MainActor
enum Rehearsal {
    private static let scene = UserDefaults.standard.string(forKey: "OrbRehearse")
    private static let preview = UserDefaults.standard.string(forKey: "OrbPreview").flatMap(OrbState.init)

    static var isOn: Bool { scene != nil || preview != nil }

    /// 진짜 키와 사용액을 건드리지 않도록 저장하는 곳을 따로 쓴다.
    private static let keyStore = KeyStore(service: "dev.orb-wallpaper.OrbWallpaper.rehearsal")

    static func preferences() -> Preferences {
        _ = keyStore.delete()
        UserDefaults.standard.removePersistentDomain(forName: "orb-rehearsal")
        let preferences = Preferences(defaults: UserDefaults(suiteName: "orb-rehearsal")!, keyStore: keyStore)
        preferences.provider = .claude
        return preferences
    }

    static func account() -> ChatGPTAccount {
        // 브라우저 대신 주소를 찍어 내보낸다.
        ChatGPTAccount(keyStore: KeyStore(service: keyStore.service, account: "chatgpt")) { url in
            print("sign-in url: \(url.absoluteString)")
            fflush(stdout)
        }
    }

    static func assistant(_ preferences: Preferences, connect: @escaping () throws(ChatError) -> Assistant.Connection) -> Assistant? {
        let canned: () throws(ChatError) -> Assistant.Connection = {
            Assistant.Connection(service: ClaudeService(model: .opus), transport: CannedReply(usesTools: scene == "tools"), isMetered: true)
        }
        switch scene {
        case "reply", "wait", "tools":
            _ = preferences.saveKey("rehearsal")
            return Assistant(preferences: preferences, listener: CannedVoice(), connect: canned)
        case "microphone":
            _ = preferences.saveKey("rehearsal")
            return Assistant(preferences: preferences, connect: canned)
        case "badkey":
            _ = preferences.saveKey("sk-ant-invalid")
            return Assistant(preferences: preferences, connect: connect)
        default:
            return nil
        }
    }

    static func run(on app: AppDelegate) {
        app.model.preview = preview
        switch scene {
        case "signin":
            app.preferences.provider = .chatGPT
            app.account.signIn()
            app.openSettings()
        case "reply", "badkey", "tools":
            app.askOrSetUp()
            app.assistant.ask("하늘은 왜 파란색이야?")
        case "microphone":
            app.askOrSetUp()
            app.assistant.startListening()
        case "settings":
            // 붙여넣기 단축키는 메인 메뉴에 붙여넣기 항목이 있어야 듣는다.
            let menus = NSApp.mainMenu?.items.compactMap(\.submenu) ?? []
            let canPaste = menus.flatMap(\.items).contains { $0.action == #selector(NSText.paste(_:)) }
            print("paste shortcut: \(canPaste)")
            let saved = app.preferences.saveKey("x") == nil && keyStore.load() == "x"
            let deleted = app.preferences.deleteKey() == nil && keyStore.load() == nil
            print("keychain round trip: \(saved && deleted)")
            fflush(stdout)
            app.openSettings()
        default:
            break
        }
    }

    /// 마이크 없이 정해진 말을 알아들은 척한다.
    private final class CannedVoice: Hearing {
        private var talking: Task<Void, Never>?
        var level: Float { talking == nil ? 0 : DemoVoice.level(at: ProcessInfo.processInfo.systemUptime) }

        func start(language: Locale, onText: @escaping @MainActor (String) -> Void) async throws {
            talking = Task {
                for text in ["하늘은", "하늘은 왜", "하늘은 왜 파란색이야"] {
                    try? await Task.sleep(for: .milliseconds(300))
                    if !Task.isCancelled { onText(text) }
                }
            }
        }

        func finish() async -> String {
            cancel()
            return "하늘은 왜 파란색이야?"
        }

        func cancel() {
            talking?.cancel()
            talking = nil
        }
    }

    private struct CannedReply: ChatTransport {
        let usesTools: Bool

        func lines(for body: Data) async throws -> AsyncThrowingStream<String, any Error> {
            let results = String(decoding: body, as: UTF8.self).components(separatedBy: "\"tool_result\"").count - 1
            guard usesTools, results < 3 else { return answer() }
            let calls = results == 0
                ? [("open_app", #"{"name":"계산기"}"#), ("find_files", #"{"name":"icon-check"}"#)]
                : [("add_calendar_event", #"{"title":"치과","start":"2027-01-04T15:00","end":"2027-01-04T16:00","location":"강남역"}"#)]
            return AsyncThrowingStream { stream in
                for (index, call) in calls.enumerated() {
                    stream.yield(#"data: {"type":"content_block_start","index":\#(index),"content_block":{"type":"tool_use","id":"t\#(results + index)","name":"\#(call.0)","input":\#(call.1)}}"#)
                }
                stream.yield(#"data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{}}"#)
                stream.yield(#"data: {"type":"message_stop"}"#)
                stream.finish()
            }
        }

        private func answer() -> AsyncThrowingStream<String, any Error> {
            AsyncThrowingStream { stream in
                Task {
                    try await Task.sleep(for: .seconds(1))
                    stream.yield(#"data: {"type":"message_start","message":{"model":"claude-opus-5-6","usage":{"input_tokens":500}}}"#)
                    stream.yield(#"data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#)
                    let words = "햇빛이 공기를 지날 때, 파란빛이 다른 색보다 훨씬 많이 흩어져서 하늘 어디를 봐도 파란빛이 눈에 들어와요. 해 질 녘에는 붉은빛만 남아요."
                    for word in words.split(separator: " ") {
                        stream.yield(#"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\#(word) "}}"#)
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    stream.yield(#"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":80}}"#)
                    stream.yield(#"data: {"type":"message_stop"}"#)
                    stream.finish()
                }
            }
        }
    }
}
#endif
