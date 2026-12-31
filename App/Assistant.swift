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
    /// 지금 쓰는 도구.
    private(set) var activity: String?
    /// 사용자의 대답을 기다리는 일.
    private(set) var approval: Approval?

    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let connect: () throws(ChatError) -> Connection
    @ObservationIgnored private let tools: DeskTools
    @ObservationIgnored private let memory: Memory
    /// 질문 하나가 끝났을 때. 답이나 오류를 알린다.
    @ObservationIgnored var onFinish: (_ question: String, _ result: String) -> Void = { _, _ in }
    @ObservationIgnored private var lastAsked = Date.distantPast
    /// 허락을 물을 때. 커튼이 닫혀 있으면 열어야 한다.
    @ObservationIgnored var onApproval: () -> Void = {}
    @ObservationIgnored private var answering: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private let listener: any Hearing
    @ObservationIgnored private let speaker: Speaker
    @ObservationIgnored private var conversation = Conversation()

    /// 새 일을 시작할 때마다 1씩 는다. 멈춘 일이 뒤늦게 끝나며 새 일의 상태를 바꾸는 것을 막는다.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var typingLevel: Float = 0
    @ObservationIgnored private var stoppedTalkingAt: Date?

    init(
        preferences: Preferences, tools: DeskTools, memory: Memory, speaker: Speaker, listener: (any Hearing)? = nil,
        connect: @escaping () throws(ChatError) -> Connection
    ) {
        self.preferences = preferences
        (self.tools, self.memory, self.speaker) = (tools, memory, speaker)
        self.listener = listener ?? Listener()
        self.connect = connect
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

    /// 어느 서비스에 어떤 길로 물을지.
    struct Connection {
        let service: any Service
        let transport: any ChatTransport
        /// 쓴 만큼 돈이 나가서 월 한도를 지켜야 하는지.
        let isMetered: Bool
    }

    var isBusy: Bool { state != .idle && state != .error }

    // MARK: 말로 묻기

    func startListening() {
        let turn = begin(.listening)
        heard = ""
        speaker.warmUp()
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
        // 한참 만에 다시 물으면 새 이야기로 본다. 오래가야 할 것은 기억에 있다.
        if lastAsked.timeIntervalSinceNow < -3 * 3600 { conversation = Conversation() }
        lastAsked = .now

        let connection: Connection
        do { connection = try connect() } catch { return fail(error.message) }
        guard !connection.isMetered || preferences.spentThisMonth < preferences.monthlyLimit else {
            return fail(ChatError.limitReached(dollars: preferences.monthlyLimit).message)
        }

        let readsAloud = aloud || preferences.readsTypedAnswers
        if readsAloud { speaker.warmUp() }
        work = Task { [conversation, facts = memory.facts] in
            do {
                try await conversation.ask(text, now: .now, memory: facts, of: connection.service, via: connection.transport) { event in
                    await self.receive(event, turn: turn, aloud: readsAloud)
                } runTool: { call in
                    await self.use(call, turn: turn, aloud: readsAloud)
                }
                guard turn == self.turn else { return }
                work = nil
                if readsAloud, let rest = sentences.finish() { speaker.say(rest) }
                if !speaker.isSpeaking { state = .idle }
                onFinish(text, answer.trimmingCharacters(in: .whitespacesAndNewlines))
            } catch {
                guard turn == self.turn, !(error is CancellationError) else { return }
                let reason = (error as? ChatError ?? .other(error.localizedDescription)).message
                fail(reason)
                onFinish(text, reason)
            }
        }
    }

    /// 맞춰 둔 알림을 말로 알려 준다. 다른 일을 하는 중이면 방해하지 않고 macOS 알림에 맡긴다.
    func announce(_ text: String) {
        guard !isBusy else { return }
        _ = begin(.speaking)
        (question, answer) = ("", text)
        speaker.say(text)
    }

    /// 목소리를 고를 때 들어 보는 말.
    func tryVoice() {
        guard !isBusy else { return }
        announce("안녕하세요, 오브예요. 오늘 하루도 잘 챙겨 드릴게요.")
    }

    @ObservationIgnored private var sentences = SentenceSplitter()

    private func receive(_ event: Conversation.Event, turn: Int, aloud: Bool) {
        // 멈춘 질문이라도 이미 쓴 돈은 센다.
        if case .cost(let dollars) = event { preferences.spend(dollars) }
        guard turn == self.turn else { return }
        if event == .searchingWeb { startUsing("웹을 찾아보고 있어요", aloud: aloud) }
        guard case .text(let piece) = event else { return }
        activity = nil
        answer += piece
        state = .speaking
        typingLevel = 1
        if aloud { sentences.add(piece).forEach(speaker.say) }
    }

    // MARK: 도구

    private func use(_ call: ToolCall, turn: Int, aloud: Bool) async -> ToolResult {
        guard turn == self.turn else { return ToolResult("멈췄다.", isError: true) }
        startUsing(DeskTool(rawValue: call.name)?.activity ?? "작업하고 있어요", aloud: aloud)
        let result = await tools.run(call) { approval in
            await self.ask(for: approval, turn: turn, aloud: aloud)
        }
        #if DEBUG
        NSLog("도구 %@: %@ [사진 %d바이트]", call.name, result.text, result.image?.count ?? 0)
        #endif
        if turn == self.turn {
            activity = nil
            state = .thinking
        }
        return result
    }

    private func startUsing(_ title: String, aloud: Bool) {
        activity = title
        state = .working
        // 도구를 쓰기 전에 한 말과 쓴 뒤에 할 말을 나눈다.
        if !answer.isEmpty, !answer.hasSuffix("\n") {
            answer += "\n"
            if aloud { sentences.add("\n").forEach(speaker.say) }
        }
    }

    private func ask(for approval: Approval, turn: Int, aloud: Bool) async -> Bool {
        guard turn == self.turn else { return false }
        self.approval = approval
        state = .needsApproval
        onApproval()
        if aloud { speaker.say(approval.question) }
        let isAllowed = await withCheckedContinuation { answering = $0 }
        if turn == self.turn, isAllowed { state = .working }
        return isAllowed
    }

    func answerApproval(_ isAllowed: Bool) {
        approval = nil
        answering?.resume(returning: isAllowed)
        answering = nil
    }

    // MARK: 멈추기

    /// 커튼을 닫았을 때. 하던 일은 끝까지 하고, 끝나면 `onFinish`로 알린다.
    func curtainClosed() {
        // 듣던 중이면 마음을 바꾼 것이고, 답이 다 나온 뒤면 더 들을 필요가 없는 것이다.
        if state == .listening || (state == .speaking && work == nil) { stop() }
    }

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
        activity = nil
        answerApproval(false)
        state = newState
        return turn
    }

    private func fail(_ message: String) {
        work = nil
        listener.cancel()
        activity = nil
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
