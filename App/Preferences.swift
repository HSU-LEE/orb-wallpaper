import ClaudeChat
import Foundation
import Observation

/// 사용자가 고른 설정과 이번 달 사용액. 키를 뺀 나머지는 UserDefaults에 저장한다.
@MainActor @Observable
final class Preferences {
    var model: ClaudeModel {
        didSet { defaults.set(model.rawValue, forKey: "model") }
    }
    /// 이번 달에 쓸 수 있는 돈(달러).
    var monthlyLimit: Double {
        didSet { defaults.set(monthlyLimit, forKey: "monthlyLimit") }
    }
    private(set) var spending: Spending {
        didSet { defaults.set(try? JSONEncoder().encode(spending), forKey: "spending") }
    }
    /// 키체인을 매번 열지 않도록 한 번 읽어 들고 있는다.
    private(set) var key: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let keyStore: KeyStore

    init(defaults: UserDefaults = .standard, keyStore: KeyStore = KeyStore()) {
        self.defaults = defaults
        self.keyStore = keyStore
        model = defaults.string(forKey: "model").flatMap(ClaudeModel.init) ?? .opus
        monthlyLimit = defaults.object(forKey: "monthlyLimit") as? Double ?? 5
        spending = defaults.data(forKey: "spending").flatMap { try? JSONDecoder().decode(Spending.self, from: $0) } ?? Spending()
        key = keyStore.load()
    }

    var spentThisMonth: Double { spending.dollars(at: .now) }

    func spend(_ dollars: Double) { spending.add(dollars, at: .now) }

    /// 성공하면 nil, 실패하면 이유.
    func saveKey(_ newKey: String) -> String? {
        let problem = keyStore.save(newKey)
        if problem == nil { key = newKey }
        return problem
    }

    func deleteKey() -> String? {
        let problem = keyStore.delete()
        if problem == nil { key = nil }
        return problem
    }
}

extension ClaudeModel {
    var title: String {
        switch self {
        case .opus: "Opus 5.6 (더 똑똑함)"
        case .sonnet: "Sonnet 5.6 (절반 가격)"
        }
    }
}
