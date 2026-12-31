import Foundation

/// 시간을 흘려보내며 지금 모습을 목표 상태의 모습으로 부드럽게 옮긴다.
///
/// 회전이나 파동은 "빠르기 × 시간"으로 구하지 않고 매 프레임 조금씩 더해 간다.
/// 곱해서 구하면 빠르기가 바뀌는 순간 각도가 확 튀기 때문이다.
public struct OrbAnimator: Equatable, Sendable {
    /// 한 프레임으로 인정하는 가장 긴 시간(초). 잠자기에서 깨어나도 튀지 않게 한다.
    static let longestFrame: Float = 0.1
    private static let lookSpeed: Float = 4
    private static let levelSpeed: Float = 14

    public var state: OrbState = .idle
    /// 목소리 크기. 0에서 1.
    public var level: Float = 0

    public private(set) var look: OrbLook
    private(set) var smoothLevel: Float = 0
    private(set) var breathPhase = 0.0
    private(set) var spinAngle = 0.0
    private(set) var twistAngle = 0.0
    private(set) var wobblePhase = 0.0
    private(set) var ripplePhase = 0.0
    private(set) var orbitAngle = 0.0

    public init(state: OrbState = .idle) {
        self.state = state
        look = .look(for: state)
    }

    public mutating func advance(by seconds: Float) {
        let dt = min(max(seconds, 0), Self.longestFrame)
        look = look.mixed(with: .look(for: state), amount: 1 - exp(-dt * Self.lookSpeed))
        smoothLevel += (min(max(level, 0), 1) - smoothLevel) * (1 - exp(-dt * Self.levelSpeed))

        breathPhase += Double(look.breathSpeed * dt)
        spinAngle += Double(look.spin * dt)
        twistAngle += Double(look.twist * dt)
        wobblePhase += Double(look.wobbleSpeed * dt)
        ripplePhase += Double(7 * dt)
        orbitAngle += Double(1.1 * dt)
    }

    /// 쓰고 있는 도구를 나타내는 위성들의 위치와 크기.
    public func satellites(count: Int) -> [(position: SIMD3<Float>, scale: Float)] {
        (0..<count).map { index in
            let share = Double(index) / Double(count)
            let angle = orbitAngle + share * 2 * .pi
            let tilt = 0.35 + share * 0.9
            let flat = SIMD3(cos(angle), 0, sin(angle)) * 1.45
            let position = SIMD3(flat.x, flat.z * sin(tilt), flat.z * cos(tilt))
            return (SIMD3<Float>(position), look.satellites)
        }
    }
}
