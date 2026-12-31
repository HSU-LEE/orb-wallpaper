/// 구체의 모습을 정하는 숫자들. 모양을 바꾸고 싶으면 아래 표의 값을 고치면 된다.
public struct OrbLook: Equatable, Sendable {
    /// 빨강, 초록, 파랑. 0에서 1.
    public var color: SIMD3<Float>
    public var radius: Float = 1
    /// 숨 쉬는 폭과 빠르기.
    public var breath: Float = 0
    public var breathSpeed: Float = 1
    /// 구체 전체가 도는 빠르기.
    public var spin: Float = 0
    /// 가운데 띠가 양 끝보다 얼마나 더 빨리 도는지. 소용돌이를 만든다.
    public var twist: Float = 0
    /// 표면이 일렁이는 폭과 빠르기.
    public var wobble: Float = 0
    public var wobbleSpeed: Float = 1
    /// 목소리 크기에 따라 더 출렁이는 폭.
    public var voiceWobble: Float = 0
    /// 목소리에 맞춰 퍼지는 파동의 폭.
    public var ripple: Float = 0
    /// 위성이 보이는 정도. 0에서 1.
    public var satellites: Float = 0

    public static func look(for state: OrbState) -> OrbLook {
        switch state {
        case .idle:
            OrbLook(color: [0.30, 0.50, 1.00], breath: 0.05, breathSpeed: 1.2, spin: 0.12, wobble: 0.03, wobbleSpeed: 0.5)
        case .listening:
            OrbLook(color: [0.15, 0.95, 0.90], radius: 1.05, breath: 0.02, spin: 0.15, wobble: 0.03, wobbleSpeed: 1.5, voiceWobble: 0.16)
        case .thinking:
            OrbLook(color: [0.65, 0.40, 1.00], radius: 0.78, breath: 0.03, breathSpeed: 3, spin: 0.6, twist: 2.2, wobble: 0.08, wobbleSpeed: 1.5)
        case .working:
            OrbLook(color: [0.30, 0.95, 0.45], radius: 0.85, breath: 0.02, breathSpeed: 2, spin: 0.5, wobble: 0.03, satellites: 1)
        case .speaking:
            OrbLook(color: [1.00, 0.50, 0.75], breath: 0.02, spin: 0.2, wobble: 0.03, wobbleSpeed: 0.8, voiceWobble: 0.07, ripple: 0.05)
        case .needsApproval:
            OrbLook(color: [1.00, 0.55, 0.10], radius: 0.95, breathSpeed: 0, wobbleSpeed: 0)
        case .error:
            OrbLook(color: [0.45, 0.45, 0.47], radius: 0.85, breath: 0.01, breathSpeed: 0.5, spin: 0.03, wobbleSpeed: 0)
        }
    }

    /// `amount`가 0이면 지금 모습, 1이면 `other`.
    func mixed(with other: OrbLook, amount: Float) -> OrbLook {
        func mix(_ path: KeyPath<OrbLook, Float>) -> Float {
            self[keyPath: path] + (other[keyPath: path] - self[keyPath: path]) * amount
        }
        return OrbLook(
            color: color + (other.color - color) * amount,
            radius: mix(\.radius), breath: mix(\.breath), breathSpeed: mix(\.breathSpeed),
            spin: mix(\.spin), twist: mix(\.twist), wobble: mix(\.wobble), wobbleSpeed: mix(\.wobbleSpeed),
            voiceWobble: mix(\.voiceWobble), ripple: mix(\.ripple), satellites: mix(\.satellites)
        )
    }
}
