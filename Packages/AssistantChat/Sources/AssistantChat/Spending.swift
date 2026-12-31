import Foundation

public enum ClaudeModel: String, CaseIterable, Sendable {
    case opus = "claude-opus-5-6"
    case sonnet = "claude-sonnet-5-6"
}

/// 토큰 100만 개당 달러. 2026년 12월 기준이며 가격이 바뀌면 여기를 고친다.
struct Price {
    /// 웹 검색 한 번.
    static let webSearch = 0.01

    var input, output, cacheRead, cacheWrite: Double

    static func of(_ model: String) -> Price {
        switch model {
        case ClaudeModel.opus.rawValue: Price(input: 4, output: 20, cacheRead: 0.2, cacheWrite: 5)
        case ClaudeModel.sonnet.rawValue: Price(input: 2, output: 10, cacheRead: 0.1, cacheWrite: 2.5)
        // 거절된 질문을 대신 답하는 예비 모델들. 가장 비싼 값으로 잡아 적게 어림하는 일을 피한다.
        default: Price(input: 5, output: 25, cacheRead: 0.5, cacheWrite: 6.25)
        }
    }

    func dollars(for usage: JSONValue) -> Double {
        func tokens(_ key: String) -> Double { Double(usage[key]?.int ?? 0) }
        return (tokens("input_tokens") * input + tokens("output_tokens") * output
            + tokens("cache_read_input_tokens") * cacheRead
            + tokens("cache_creation_input_tokens") * cacheWrite) / 1_000_000
    }
}

/// 이번 달에 쓴 돈의 어림값. 달이 바뀌면 0부터 다시 센다.
public struct Spending: Codable, Equatable, Sendable {
    private var month = ""
    private var dollars = 0.0

    public init() {}

    public func dollars(at date: Date) -> Double {
        month == Self.month(of: date) ? dollars : 0
    }

    public mutating func add(_ amount: Double, at date: Date) {
        dollars = dollars(at: date) + amount
        month = Self.month(of: date)
    }

    public static func text(_ dollars: Double) -> String {
        String(format: "$%.2f", dollars)
    }

    private static func month(of date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        return "\(parts.year!)-\(parts.month!)"
    }
}
