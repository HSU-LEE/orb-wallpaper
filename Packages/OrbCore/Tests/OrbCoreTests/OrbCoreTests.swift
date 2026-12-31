import Foundation
import Testing
@testable import OrbCore

private let frame: Float = 1 / 60

/// 한 상태로 충분히 오래 둔 애니메이터.
private func settled(_ state: OrbState, level: Float = 0, seconds: Float = 5) -> OrbAnimator {
    var animator = OrbAnimator()
    animator.state = state
    animator.level = level
    for _ in 0..<Int(seconds / frame) { animator.advance(by: frame) }
    return animator
}

private func distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
    let d = a - b
    return (d * d).sum().squareRoot()
}

/// 한 프레임 사이에 가장 많이 움직인 입자의 이동 거리.
private func biggestStep(_ animator: inout OrbAnimator, _ field: ParticleField) -> Float {
    let before = field.particles(for: animator)
    animator.advance(by: frame)
    return zip(before, field.particles(for: animator)).map { distance($0.position, $1.position) }.max()!
}

@Test(arguments: OrbState.allCases)
func particlesStayOnScreen(_ state: OrbState) {
    let field = ParticleField(count: 500)
    for level: Float in [0, 1] {
        for particle in field.particles(for: settled(state, level: level)) {
            let radius = distance(particle.position, .zero)
            #expect(radius.isFinite && radius < 1.6)
            #expect((0...1).contains(particle.brightness))
        }
    }
}

@Test func everyStateLooksDifferent() {
    let looks = OrbState.allCases.map(OrbLook.look(for:))
    for i in looks.indices {
        for j in looks.indices where j > i { #expect(looks[i] != looks[j]) }
    }
}

/// 오래 켜 둔 뒤에 상태를 바꿔도 입자가 순간이동하지 않는다.
@Test func changingStateNeverJumps() {
    let field = ParticleField(count: 300)
    var animator = settled(.thinking, seconds: 600)
    for state in OrbState.allCases {
        animator.state = state
        animator.level = 1
        for _ in 0..<30 { #expect(biggestStep(&animator, field) < 0.15) }
    }
}

@Test func waitingForApprovalHoldsStill() {
    let field = ParticleField(count: 300)
    var waiting = settled(.needsApproval)
    var thinking = settled(.thinking)
    #expect(biggestStep(&waiting, field) < 0.001)
    #expect(biggestStep(&thinking, field) > 0.01)
}

@Test(arguments: [OrbState.listening, .speaking])
func voiceMovesTheOrb(_ state: OrbState) {
    let field = ParticleField(count: 300)
    let quiet = field.particles(for: settled(state, level: 0))
    let loud = field.particles(for: settled(state, level: 1))
    let moved = zip(quiet, loud).map { distance($0.position, $1.position) }.max()!
    #expect(moved > 0.06)
    // 그래도 구체로 보일 만큼만 움직인다.
    #expect(moved < 0.25)
}

@Test func satellitesOnlyWhileWorking() {
    for state in OrbState.allCases {
        let shown = settled(state).satellites(count: 3).allSatisfy { $0.scale > 0.9 }
        let hidden = settled(state).satellites(count: 3).allSatisfy { $0.scale < 0.01 }
        #expect(state == .working ? shown : hidden)
    }
}

@Test func errorIsGrey() {
    let color = settled(.error).look.color
    #expect(color.max() - color.min() < 0.05)
}

/// 잠자기에서 깨어난 뒤처럼 시간이 한꺼번에 흘러도 튀지 않는다.
@Test func longPauseCountsAsOneShortFrame() {
    var slept = settled(.idle), awake = slept
    slept.advance(by: 3600)
    awake.advance(by: OrbAnimator.longestFrame)
    #expect(slept == awake)
}

@Test func demoVoiceStaysInRange() {
    let levels = stride(from: 0.0, to: 20, by: 0.05).map(DemoVoice.level(at:))
    #expect(levels.allSatisfy { (0...1).contains($0) })
    #expect(levels.max()! - levels.min()! > 0.5)
}

/// `from`에서 `to`까지 `seconds` 동안 고르게 끌었을 때.
private func pull(shown: Double, from: Double, to: Double, seconds: Double) -> (shown: Double, opens: Bool) {
    var pull = Pull(shown: shown, height: 1000, y: from, time: 0)
    for step in 1...20 {
        let share = Double(step) / 20
        pull.move(to: from + (to - from) * share, time: seconds * share)
    }
    return (pull.shown, pull.endsOpen(at: seconds))
}

@Test func curtainFollowsTheMouse() {
    #expect(pull(shown: 0, from: 990, to: 690, seconds: 2).shown == 300)
    #expect(pull(shown: 0, from: 500, to: 900, seconds: 2).shown == 0)
    #expect(pull(shown: 1000, from: 500, to: 100, seconds: 2).shown == 1000)
}

@Test func slowPullOpensOnlyWhenPulledFarEnough() {
    #expect(!pull(shown: 0, from: 990, to: 890, seconds: 2).opens)
    #expect(pull(shown: 0, from: 990, to: 690, seconds: 2).opens)
    #expect(pull(shown: 1000, from: 100, to: 200, seconds: 2).opens)
    #expect(!pull(shown: 1000, from: 100, to: 400, seconds: 2).opens)
}

@Test func flickGoesWhereItWasThrown() {
    #expect(pull(shown: 0, from: 990, to: 890, seconds: 0.1).opens)
    #expect(!pull(shown: 1000, from: 100, to: 200, seconds: 0.1).opens)
}

@Test func louderSoundGivesHigherLevel() {
    func level(_ amplitude: Float) -> Float {
        (0..<480).map { sin(Float($0) * 0.1) * amplitude }.withUnsafeBufferPointer(Loudness.level(of:))
    }
    #expect(level(0) == 0)
    #expect(level(0.02) > 0.2 && level(0.02) < level(0.1))
    #expect(level(1) == 1)
}
