import AssistantChat
import Foundation
import Observation

/// 사용자가 고른 설정과 이번 달 사용액. 키를 뺀 나머지는 UserDefaults에 저장한다.
@MainActor @Observable
final class Preferences {
    enum Provider: String { case claude, chatGPT }

    var provider: Provider {
        didSet { defaults.set(provider.rawValue, forKey: "provider") }
    }
    /// 비어 있으면 앱이 고른다.
    var chatGPTModel: String {
        didSet { defaults.set(chatGPTModel, forKey: "chatGPTModel") }
    }
    /// 켜면 파일, 명령, 카메라, 화면을 쓸 때 매번 묻지 않는다.
    var hasFullAccess: Bool {
        didSet { defaults.set(hasFullAccess, forKey: "hasFullAccess") }
    }
    /// 신경망 목소리를 쓸지. 끄면 Mac의 기본 목소리로 읽는다.
    var usesNaturalVoice: Bool {
        didSet { defaults.set(usesNaturalVoice, forKey: "usesNaturalVoice") }
    }
    var voice: String {
        didSet { defaults.set(voice, forKey: "voice") }
    }
    /// ChatGPT 요금제에서 쓴다는 안내를 봤는지.
    var hasSeenPlanNotice: Bool {
        didSet { defaults.set(hasSeenPlanNotice, forKey: "hasSeenPlanNotice") }
    }
    var model: ClaudeModel {
        didSet { defaults.set(model.rawValue, forKey: "model") }
    }
    /// 이번 달에 쓸 수 있는 돈(달러).
    var monthlyLimit: Double {
        didSet { defaults.set(monthlyLimit, forKey: "monthlyLimit") }
    }
    /// 글로 물었을 때도 답을 소리 내어 읽을지. 말로 물으면 늘 읽는다.
    var readsTypedAnswers: Bool {
        didSet { defaults.set(readsTypedAnswers, forKey: "readsTypedAnswers") }
    }
    /// 말할 언어. 비어 있으면 Mac의 언어를 따른다.
    var speechLanguage: String {
        didSet { defaults.set(speechLanguage, forKey: "speechLanguage") }
    }
    private(set) var spending: Spending {
        didSet { defaults.set(try? JSONEncoder().encode(spending), forKey: "spending") }
    }
    /// 키체인을 매번 열지 않도록 한 번 읽어 들고 있는다.
    private(set) var key: String?

    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored private let keyStore: KeyStore

    init(defaults: UserDefaults = .standard, keyStore: KeyStore = KeyStore()) {
        self.defaults = defaults
        self.keyStore = keyStore
        provider = defaults.string(forKey: "provider").flatMap(Provider.init) ?? .chatGPT
        chatGPTModel = defaults.string(forKey: "chatGPTModel") ?? ""
        hasSeenPlanNotice = defaults.bool(forKey: "hasSeenPlanNotice")
        hasFullAccess = defaults.bool(forKey: "hasFullAccess")
        usesNaturalVoice = defaults.object(forKey: "usesNaturalVoice") as? Bool ?? true
        voice = defaults.string(forKey: "voice") ?? "F1"
        model = defaults.string(forKey: "model").flatMap(ClaudeModel.init) ?? .opus
        monthlyLimit = defaults.object(forKey: "monthlyLimit") as? Double ?? 5
        readsTypedAnswers = defaults.bool(forKey: "readsTypedAnswers")
        speechLanguage = defaults.string(forKey: "speechLanguage") ?? ""
        spending = defaults.data(forKey: "spending").flatMap { try? JSONDecoder().decode(Spending.self, from: $0) } ?? Spending()
        key = keyStore.load()
    }

    var spokenLanguage: Locale {
        Locale(identifier: speechLanguage.isEmpty ? Locale.preferredLanguages.first ?? "ko-KR" : speechLanguage)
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
