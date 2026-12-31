import ClaudeChat
import Foundation
import Observation
import OrbCore

/// 질문을 Claude에 보내고, 진행 상황을 구체의 상태로 옮긴다.
@MainActor @Observable
final class Assistant {
    private(set) var state: OrbState = .idle
    private(set) var question = ""
    private(set) var answer = ""
    private(set) var problem: String?
    /// 바탕화면 자막을 보여 줄지. 답이 끝나고 잠시 뒤에 사라진다.
    private(set) var showsCaption = false
    /// 글자가 도착할 때마다 1로 튀었다가 가라앉는다. 말하는 구체의 파동이 된다.
    @ObservationIgnored private(set) var level: Float = 0

    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let makeTransport: (String) -> any ChatTransport
    @ObservationIgnored private var conversation = Conversation()
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var hidingCaption: Task<Void, Never>?

    init(preferences: Preferences, makeTransport: @escaping (String) -> any ChatTransport = AnthropicTransport.init) {
        self.preferences = preferences
        self.makeTransport = makeTransport
    }

    var isBusy: Bool { state == .thinking || state == .speaking }

    func ask(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isBusy else { return }
        hidingCaption?.cancel()
        question = text
        answer = ""
        problem = nil
        showsCaption = true

        guard let key = preferences.key else { return fail(.noKey) }
        guard preferences.spentThisMonth < preferences.monthlyLimit else {
            return fail(.limitReached(dollars: preferences.monthlyLimit))
        }

        state = .thinking
        asking = Task { [conversation, model = preferences.model, transport = makeTransport(key)] in
            do {
                try await conversation.ask(text, model: model, now: .now, via: transport) { event in
                    await self.receive(event)
                }
                state = .idle
            } catch is CancellationError {
                state = .idle
            } catch {
                fail(error as? ChatError ?? .other(error.localizedDescription))
            }
            hideCaptionLater()
        }
    }

    /// 답변을 멈춘다. 멈춘 질문은 다음 질문에 이어지지 않는다.
    func stop() {
        asking?.cancel()
    }

    func startOver() {
        guard !isBusy else { return }
        conversation = Conversation()
        (question, answer, problem) = ("", "", nil)
        showsCaption = false
        state = .idle
    }

    /// 3D 장면이 매 프레임 부른다.
    func fadeLevel(over seconds: Float) {
        level *= exp(-seconds * 5)
    }

    private func receive(_ event: Conversation.Event) {
        switch event {
        case .text(let piece):
            guard !Task.isCancelled else { return }
            answer += piece
            state = .speaking
            level = 1
        case .cost(let dollars):
            preferences.spend(dollars)
        }
    }

    private func fail(_ error: ChatError) {
        problem = error.message
        state = .error
    }

    private func hideCaptionLater() {
        hidingCaption = Task {
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled { showsCaption = false }
        }
    }
}
