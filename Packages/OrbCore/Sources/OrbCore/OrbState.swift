/// 비서가 지금 하고 있는 일. 구체의 모습은 이 값 하나로 정해진다.
public enum OrbState: String, CaseIterable, Sendable {
    case idle, listening, thinking, working, speaking, needsApproval, error
}
