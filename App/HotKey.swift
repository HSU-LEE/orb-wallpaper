import Carbon.HIToolbox

/// 다른 앱을 쓰는 중에도 듣는 단축키 ⌃⌥O. 짧게 누른 것과 누르고 있는 것을 구별한다.
///
/// 오래된 Carbon 함수를 쓰는 이유는, 키 입력 전체를 엿보는 방식과 달리 손쉬운 사용 권한이 필요 없기 때문이다.
@MainActor
final class HotKey {
    /// 메뉴와 안내문에 보여 줄 이름.
    nonisolated static let title = "⌃⌥O"

    struct Actions {
        var tap: () -> Void
        var holdBegan: () -> Void
        var holdEnded: () -> Void
    }

    private let actions: Actions
    private var waiting: Task<Void, Never>?
    private var isHolding = false

    /// 다른 앱이 이미 쓰는 단축키라서 등록하지 못하면 nil.
    init?(_ actions: Actions) {
        self.actions = actions

        let kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        // 앱이 꺼질 때까지 살아 있는 객체라서 등록을 해제하지 않는다.
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            let hotKey = Unmanaged<HotKey>.fromOpaque(context!).takeUnretainedValue()
            let isPressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            MainActor.assumeIsolated { isPressed ? hotKey.pressed() : hotKey.released() }
            return noErr
        }, kinds.count, kinds, Unmanaged.passUnretained(self).toOpaque(), nil)

        var reference: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x4F52_4221, id: 1) // "ORB!"
        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_O), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &reference
        )
        if status != noErr { return nil }
    }

    private func pressed() {
        waiting?.cancel()
        waiting = Task {
            // 짧게 누른 것인지 잠깐 두고 본다. 길면 말의 첫머리를 놓치고, 짧으면 글로 물으려다 마이크가 켜진다.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            isHolding = true
            actions.holdBegan()
            // 키를 놓았다는 신호를 놓치면 마이크가 켜진 채로 남는다. 키가 정말 눌려 있는지 직접 확인하고,
            // 어떤 경우에도 1분이 지나면 끝낸다.
            for _ in 0..<600 {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
                if !CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_ANSI_O)) { break }
            }
            released()
        }
    }

    private func released() {
        // 신호와 직접 확인이 둘 다 알아챌 수 있으므로 먼저 온 것만 받는다.
        guard let waiting else { return }
        waiting.cancel()
        self.waiting = nil
        let wasHolding = isHolding
        isHolding = false
        if wasHolding { actions.holdEnded() } else { actions.tap() }
    }
}
