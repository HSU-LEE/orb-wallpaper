import AssistantChat
import Foundation
import Observation
import OrbCore

/// 말이나 글로 질문을 받아 Claude에 보내고, 진행 상황을 구체의 상태로 옮긴다.
@MainActor @Observable
final class Assistant {
    private(set) var state: OrbState = .idle
    /// 듣는 동안 지금까지 알아들은 말.
    private(set) var heard = ""
    private(set) var question = ""
    private(set) var answer = ""
    private(set) var problem: String?

    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let makeTransport: (String) -> any ChatTransport
    @ObservationIgnored private let listener: any Hearing
    @ObservationIgnored private let speaker = Speaker()
    @ObservationIgnored private var conversation = Conversation()

    /// 새 일을 시작할 때마다 1씩 는다. 멈춘 일이 뒤늦게 끝나며 새 일의 상태를 바꾸는 것을 막는다.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var typingLevel: Float = 0
    @ObservationIgnored private var stoppedTalkingAt: Date?

    init(
        preferences: Preferences, listener: (any Hearing)? = nil,
        makeTransport: @escaping (String) -> any ChatTransport = AnthropicTransport.init
    ) {
        self.preferences = preferences
        self.listener = listener ?? Listener()
        self.makeTransport = makeTransport
        speaker.onFinish = { [weak self] in
            // 읽을 것은 다 읽었지만 답이 더 오는 중일 수 있다.
            guard let self, work == nil, state == .speaking else { return }
            state = .idle
            #if DEBUG
            NSLog("읽기 끝, 가장 큰 소리 %.2f", loudest)
            #endif
        }
        speaker.onFirstSound = { [weak self] in
            guard let self, let start = stoppedTalkingAt else { return }
            stoppedTalkingAt = nil
            NSLog("말을 마친 뒤 첫 소리까지 %.1f초", Date.now.timeIntervalSince(start))
        }
    }

    var isBusy: Bool { state == .listening || state == .thinking || state == .speaking }

    // MARK: 말로 묻기

    func startListening() {
        let turn = begin(.listening)
        heard = ""
        work = Task {
            do {
                try await listener.start(language: preferences.spokenLanguage) { text in
                    if turn == self.turn { self.heard = text }
                }
                // 시작하는 사이에 손을 뗐다.
                if turn != self.turn { listener.cancel() }
            } catch is CancellationError {
            } catch {
                guard turn == self.turn else { return }
                fail((error as? HearingError)?.message ?? error.localizedDescription)
            }
        }
    }

    func finishListening() {
        guard state == .listening else { return }
        let turn = begin(.thinking, keepListening: true)
        work = Task {
            let text = await listener.finish()
            guard turn == self.turn else { return }
            if text.isEmpty {
                fail("잘 듣지 못했습니다. \(HotKey.title)를 누른 채로 말하고, 다 말한 뒤에 놓아 주세요.")
            } else {
                stoppedTalkingAt = .now
                ask(text, aloud: true)
            }
        }
    }

    // MARK: 묻고 답하기

    func ask(_ text: String, aloud: Bool = false) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let turn = begin(.thinking)
        question = text
        answer = ""

        guard let key = preferences.key else { return fail(ChatError.noKey.message) }
        guard preferences.spentThisMonth < preferences.monthlyLimit else {
            return fail(ChatError.limitReached(dollars: preferences.monthlyLimit).message)
        }

        let readsAloud = aloud || preferences.readsTypedAnswers
        work = Task { [conversation, model = preferences.model, transport = makeTransport(key)] in
            do {
                try await conversation.ask(text, model: model, now: .now, via: transport) { event in
                    await self.receive(event, turn: turn, aloud: readsAloud)
                }
                guard turn == self.turn else { return }
                work = nil
                if readsAloud, let rest = sentences.finish() { speaker.say(rest) }
                if !speaker.isSpeaking { state = .idle }
            } catch {
                guard turn == self.turn, !(error is CancellationError) else { return }
                fail((error as? ChatError ?? .other(error.localizedDescription)).message)
            }
        }
    }

    @ObservationIgnored private var sentences = SentenceSplitter()

    private func receive(_ event: Conversation.Event, turn: Int, aloud: Bool) {
        // 멈춘 질문이라도 이미 쓴 돈은 센다.
        if case .cost(let dollars) = event { preferences.spend(dollars) }
        guard turn == self.turn, case .text(let piece) = event else { return }
        answer += piece
        state = .speaking
        typingLevel = 1
        if aloud { sentences.add(piece).forEach(speaker.say) }
    }

    // MARK: 멈추기

    /// 듣기, 답변, 읽기를 모두 멈춘다. 멈춘 질문은 다음 질문에 이어지지 않는다.
    func stop() {
        if isBusy { _ = begin(.idle) }
    }

    func startOver() {
        _ = begin(.idle)
        conversation = Conversation()
        (question, answer) = ("", "")
    }

    /// 하던 일을 멈추고 새 일을 시작한다.
    private func begin(_ newState: OrbState, keepListening: Bool = false) -> Int {
        turn += 1
        work?.cancel()
        work = nil
        settling?.cancel()
        if !keepListening { listener.cancel() }
        speaker.stop()
        sentences = SentenceSplitter()
        problem = nil
        state = newState
        return turn
    }

    private func fail(_ message: String) {
        work = nil
        listener.cancel()
        problem = message
        state = .error
        // 오류 색을 잠시 보여 준 뒤 평소 모습으로 돌린다. 이유를 적은 글은 다음 질문까지 남는다.
        settling = Task {
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled { state = .idle }
        }
    }

    // MARK: 구체

    #if DEBUG
    @ObservationIgnored private var loudest: Float = 0
    #endif

    /// 구체를 움직일 소리 크기. 3D 장면이 매 프레임 부른다.
    func level(after seconds: Float) -> Float {
        typingLevel *= exp(-seconds * 5)
        #if DEBUG
        loudest = max(loudest, speaker.level)
        #endif
        return switch state {
        case .listening: listener.level
        // 소리 내어 읽지 않을 때는 글자가 도착하는 것에 맞춰 움직인다.
        case .speaking: speaker.isSpeaking ? speaker.level : typingLevel
        default: 0
        }
    }
}
