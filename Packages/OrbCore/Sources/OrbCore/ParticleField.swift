import Foundation

public struct Particle: Equatable, Sendable {
    public var position: SIMD3<Float>
    /// 0에서 1. 카메라 쪽(+z)이 밝고 뒤쪽이 어둡다.
    public var brightness: Float
}

/// 구 표면에 고르게 뿌린 입자들. 매 프레임의 위치를 계산한다.
public struct ParticleField: Sendable {
    private struct Seed: Sendable {
        var direction: SIMD3<Float>
        /// 표면에서 살짝 안쪽으로 들어간 정도. 껍질에 두께를 준다.
        var depth: Float
    }

    private let seeds: [Seed]
    public var count: Int { seeds.count }

    public init(count: Int) {
        // 피보나치 구: 황금각만큼 돌리며 위에서 아래로 내려오면 점이 뭉치지 않고 고르게 퍼진다.
        let goldenAngle = Double.pi * (3 - 5.0.squareRoot())
        seeds = (0..<count).map { index in
            let y = 1 - 2 * (Double(index) + 0.5) / Double(count)
            let ring = (1 - y * y).squareRoot()
            let angle = Double(index) * goldenAngle
            let scatter = (Double(index) * 0.7548776662).truncatingRemainder(dividingBy: 1)
            return Seed(
                direction: SIMD3(Float(cos(angle) * ring), Float(y), Float(sin(angle) * ring)),
                depth: Float(scatter * scatter * scatter) * 0.35
            )
        }
    }

    public func particles(for animator: OrbAnimator) -> [Particle] {
        let look = animator.look
        let level = animator.smoothLevel
        let breath = 1 + look.breath * Float(sin(animator.breathPhase))
        let wobble = look.wobble + look.voiceWobble * level
        let ripple = look.ripple * (0.15 + 0.85 * level)
        // 사인 함수의 배수가 모두 정수라 한 바퀴(2π)를 빼도 결과가 같다. 큰 수가 되기 전에 줄여 둔다.
        let wobblePhase = Self.wrapped(animator.wobblePhase)
        let ripplePhase = Self.wrapped(animator.ripplePhase)

        return seeds.map { seed in
            let d = seed.direction
            // 여러 방향의 물결을 겹쳐 불규칙해 보이는 일렁임을 만든다.
            let waves = (sin(d.x * 3 + wobblePhase) + sin(d.y * 4 - wobblePhase * 2) + sin(d.z * 5 + wobblePhase * 3)) / 3
            // 잔물결은 촘촘하고 얕게. 크고 성기면 구체가 울퉁불퉁한 덩어리로 보인다.
            let rings = sin(d.y * 14 - ripplePhase)
            let radius = look.radius * breath * (1 - seed.depth) * (1 + wobble * waves + ripple * rings)

            let angle = Self.wrapped(animator.spinAngle + animator.twistAngle * Double(1 - abs(d.y)))
            let (s, c) = (sin(angle), cos(angle))
            let position = SIMD3(d.x * c + d.z * s, d.y, d.z * c - d.x * s) * radius
            let front = min(max(position.z / max(look.radius, 0.01) * 0.5 + 0.5, 0), 1)
            return Particle(position: position, brightness: 0.2 + 0.8 * front)
        }
    }

    private static func wrapped(_ angle: Double) -> Float {
        Float(angle.truncatingRemainder(dividingBy: 2 * .pi))
    }
}
