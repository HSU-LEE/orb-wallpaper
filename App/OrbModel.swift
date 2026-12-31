import Foundation
import Observation
import OrbCore

/// 3D 장면을 보는 방법에 관한 설정. 대화와는 관계없다.
@MainActor @Observable
final class OrbModel {
    /// 메뉴에서 고른 미리 보기. nil이면 비서의 실제 상태를 보여 준다.
    var preview: OrbState?
    var isPaused = false
}
