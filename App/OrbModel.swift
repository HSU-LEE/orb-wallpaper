import Foundation
import Observation
import OrbCore

/// 메뉴와 3D 장면이 함께 보는 앱의 상태.
@MainActor @Observable
final class OrbModel {
    var state: OrbState
    var isPaused = false

    init() {
        // 실행 인자로 첫 상태를 정할 수 있다: -OrbState thinking
        let requested = UserDefaults.standard.string(forKey: "OrbState")
        state = requested.flatMap(OrbState.init) ?? .idle
    }
}
