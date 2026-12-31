#if DEBUG
import AppKit
import ClaudeChat
import OrbCore

/// 자동 화면 확인용 실행 방법. 배포용 빌드에는 들어가지 않는다.
///
/// - `-OrbPreview thinking`: 상태 하나를 미리 보기로 띄운다.
/// - `-OrbRehearse reply`: 준비된 답변으로 대화 화면을 띄운다. 네트워크를 쓰지 않는다.
/// - `-OrbRehearse badkey`: 틀린 키로 진짜 API에 물어 오류 화면을 띄운다.
/// - `-OrbRehearse settings`: 설정 창을 띄운다.
@MainActor
enum Rehearsal {
    private static var scene: String? { UserDefaults.standard.string(forKey: "OrbRehearse") }

    static func assistant(_ preferences: Preferences) -> Assistant? {
        switch scene {
        case "reply":
            _ = preferences.saveKey("rehearsal")
            return Assistant(preferences: preferences) { _ in CannedReply() }
        case "badkey":
            _ = preferences.saveKey("sk-ant-invalid")
            return Assistant(preferences: preferences)
        default:
            return nil
        }
    }

    static func run(on app: AppDelegate) {
        app.model.preview = UserDefaults.standard.string(forKey: "OrbPreview").flatMap(OrbState.init)
        switch scene {
        case "reply", "badkey":
            app.showAskPanel()
            app.assistant.ask("하늘은 왜 파란색이야?")
        case "settings":
            // 붙여넣기 단축키는 메인 메뉴에 붙여넣기 항목이 있어야 듣는다.
            let menus = NSApp.mainMenu?.items.compactMap(\.submenu) ?? []
            let canPaste = menus.flatMap(\.items).contains { $0.action == #selector(NSText.paste(_:)) }
            print("paste shortcut: \(canPaste)")
            print("keychain round trip: \(app.preferences.saveKey("x") == nil && KeyStore.load() == "x" && app.preferences.deleteKey() == nil && KeyStore.load() == nil)")
            fflush(stdout)
            app.openSettings()
        default:
            break
        }
    }

    private struct CannedReply: ChatTransport {
        func lines(for body: Data) async throws -> AsyncThrowingStream<String, any Error> {
            AsyncThrowingStream { stream in
                Task {
                    try await Task.sleep(for: .seconds(1))
                    stream.yield(#"data: {"type":"message_start","message":{"model":"claude-opus-5-6","usage":{"input_tokens":500}}}"#)
                    stream.yield(#"data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#)
                    let words = "햇빛이 공기를 지날 때 파란빛이 다른 색보다 훨씬 많이 흩어져서, 하늘 어디를 봐도 파란빛이 눈에 들어오기 때문이에요. 해 질 녘에는 빛이 더 긴 길을 지나면서 파란빛이 다 흩어지고 붉은빛만 남아요."
                    for word in words.split(separator: " ") {
                        stream.yield(#"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\#(word) "}}"#)
                        try await Task.sleep(for: .milliseconds(250))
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
