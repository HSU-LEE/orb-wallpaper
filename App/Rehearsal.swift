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
/// - `-OrbRehearse full`: 전체 권한으로 파일, 명령, 화면, 카메라, 알림을 차례로 쓴다.
/// - `-OrbRehearse background`: 묻자마자 커튼을 닫는다.
/// - `-OrbRehearse voice`: 신경망 목소리를 내려받아 읽는다.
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
        preferences.usesNaturalVoice = scene == "voice"
        return preferences
    }

    static func account() -> ChatGPTAccount {
        // 브라우저 대신 주소를 찍어 내보낸다.
        ChatGPTAccount(keyStore: KeyStore(service: keyStore.service, account: "chatgpt")) { url in
            print("sign-in url: \(url.absoluteString)")
            fflush(stdout)
        }
    }

    static func assistant(
        _ preferences: Preferences, _ tools: DeskTools, _ memory: Memory, _ speaker: Speaker,
        connect: @escaping () throws(ChatError) -> Assistant.Connection
    ) -> Assistant {
        let rounds: [[(String, String)]] = switch scene {
        case "tools": [
            [("open_app", #"{"name":"계산기"}"#), ("find_files", #"{"name":"icon-check"}"#)],
            [("add_calendar_event", #"{"title":"치과","start":"2027-01-04T15:00","end":"2027-01-04T16:00","location":"강남역"}"#)],
        ]
        case "full": [
            [("write_file", #"{"path":"~/orb-test/메모.txt","content":"우유 사기"}"#), ("write_file", #"{"path":"~/orb-test/메모.txt","content":"우유와 빵 사기"}"#)],
            [("read_file", #"{"path":"~/orb-test/메모.txt"}"#), ("run_command", #"{"command":"ls ~/orb-test; echo 오류 >&2; exit 3","purpose":"확인"}"#)],
            [("move_to_trash", #"{"path":"~/orb-test"}"#), ("set_volume", #"{"percent":30}"#), ("remember", #"{"fact":"사용자는 빵을 좋아한다."}"#)],
            [("look_at_screen", "{}"), ("look_through_camera", "{}"), ("run_command", #"{"command":"rm","purpose":"잘못 쓴 명령"}"#)],
            [("set_reminder", "{\"text\":\"빵 사러 갈 시간이에요.\",\"time\":\"\(soon)\"}"), ("list_reminders", "{}")],
        ]
        default: []
        }
        let canned: () throws(ChatError) -> Assistant.Connection = {
            Assistant.Connection(service: ClaudeService(model: .opus), transport: CannedReply(rounds: rounds), isMetered: true)
        }
        _ = preferences.saveKey(scene == "badkey" ? "sk-ant-invalid" : "rehearsal")
        preferences.hasFullAccess = scene == "full"
        return Assistant(
            preferences: preferences, tools: tools, memory: memory, speaker: speaker,
            listener: scene == "microphone" ? nil : CannedVoice(), connect: scene == "badkey" ? connect : canned
        )
    }

    /// 10초 뒤의 시각.
    private static var soon: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.string(from: .now + 10)
    }

    static func run(on app: AppDelegate) {
        app.model.preview = preview
        switch scene {
        case "signin":
            app.preferences.provider = .chatGPT
            app.account.signIn()
            app.openSettings()
        case "background":
            app.askOrSetUp()
            app.assistant.ask("하늘은 왜 파란색이야?")
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                app.askOrSetUp() // 답이 오기 전에 닫는다
            }
        case "voice":
            app.askOrSetUp()
            app.library.download()
            Task {
                while app.library.state != .ready {
                    if case .failed(let reason) = app.library.state { return print("natural voice: \(reason)") }
                    try? await Task.sleep(for: .milliseconds(200))
                }
                let start = Date.now
                let buffer = await app.library.sound(for: "안녕하세요, 오브예요. 내일 오후 세 시에 치과 예약이 있어요.", language: "ko", voice: "F1")
                let middle = Date.now
                _ = await app.library.sound(for: "비가 온다고 하니까 우산도 챙기세요.", language: "ko", voice: "F1")
                let level = buffer.map { Loudness.level(of: UnsafeBufferPointer(start: $0.floatChannelData![0], count: Int($0.frameLength))) } ?? 0
                print(String(
                    format: "natural voice: %.1f초 분량, 처음 %.1f초, 다음 문장 %.1f초, 크기 %.2f",
                    Double(buffer?.frameLength ?? 0) / (buffer?.format.sampleRate ?? 1), middle.timeIntervalSince(start), Date.now.timeIntervalSince(middle), level
                ))
                fflush(stdout)
                app.assistant.tryVoice()
            }
        case "full":
            app.askOrSetUp()
            app.assistant.ask("부탁한 일을 다 해 줘")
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
        /// 차례로 부탁할 도구들. 다 하고 나면 답한다.
        let rounds: [[(String, String)]]

        func lines(for body: Data) async throws -> AsyncThrowingStream<String, any Error> {
            let results = String(decoding: body, as: UTF8.self).components(separatedBy: "\"tool_result\"").count - 1
            var asked = 0
            guard let calls = rounds.first(where: { round in
                defer { asked += round.count }
                return asked == results
            }) else { return answer() }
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
