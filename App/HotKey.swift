import Carbon.HIToolbox

/// 다른 앱을 쓰는 중에도 듣는 단축키 ⌃⌥O.
///
/// 오래된 Carbon 함수를 쓰는 이유는, 키 입력 전체를 엿보는 방식과 달리 손쉬운 사용 권한이 필요 없기 때문이다.
@MainActor
final class HotKey {
    /// 메뉴에 보여 줄 이름.
    static let title = "⌃⌥O"

    private let action: () -> Void

    /// 다른 앱이 이미 쓰는 단축키라서 등록하지 못하면 nil.
    init?(action: @escaping () -> Void) {
        self.action = action

        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // 앱이 꺼질 때까지 살아 있는 객체라서 등록을 해제하지 않는다.
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            let hotKey = Unmanaged<HotKey>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { hotKey.action() }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)

        var reference: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x4F52_4221, id: 1) // "ORB!"
        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_O), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &reference
        )
        if status != noErr { return nil }
    }
}
