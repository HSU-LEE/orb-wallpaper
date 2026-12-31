import Foundation

/// 요청을 보내고 답변을 줄 단위로 받는 통로.
///
/// 지금은 사용자의 API 키로 Anthropic에 바로 보낸다. 나중에 내 서버를 거치게 되면 이것만 새로 만들면 된다.
public protocol ChatTransport: Sendable {
    func lines(for body: Data) async throws -> AsyncThrowingStream<String, any Error>
}

/// 대화 하나. 지금까지 오간 말을 기억하고 다음 질문에 함께 보낸다.
public actor Conversation {
    public enum Event: Equatable, Sendable {
        case text(String)
        /// 이번 질문에 든 돈의 어림값. 답변이 실패하거나 중단돼도 그때까지 쓴 만큼 알린다.
        case cost(dollars: Double)
    }

    static let instructions = """
        당신은 사용자의 Mac 바탕화면에 사는 비서 "오브"입니다. 답변은 구체 아래에 자막으로 뜨고, 소리로 읽히기도 합니다.
        - 사용자가 쓴 언어로, 말하듯 짧게 답하세요. 보통 한두 문장이면 됩니다. 자세히 알려 달라고 하면 길게 답해도 됩니다.
        - 질문은 음성 인식을 거쳤을 수 있으니, 잘못 들린 듯한 말은 뜻을 헤아려 알아들으세요.
        - 자막은 서식을 표시하지 못합니다. 마크다운, 표, 이모지, 코드 블록을 쓰지 마세요.
        - 아직 화면, 파일, 일정, 웹을 볼 수 없고 앱을 조작할 수도 없습니다. 그런 부탁을 받으면 못 한다고 솔직히 말하세요.
        - 질문 앞의 <now> 안에는 앱이 넣은 현재 시각이 있습니다.
        """

    private let pause: @Sendable (Double) async throws -> Void
    private(set) var messages: [JSONValue] = []

    public init() {
        self.init { try await Task.sleep(for: .seconds($0)) }
    }

    init(pause: @escaping @Sendable (Double) async throws -> Void) {
        self.pause = pause
    }

    /// 답변이 끝까지 오면 돌아온다. 실패하면 질문도 기억에서 빼서 대화를 묻기 전으로 되돌린다.
    public func ask(
        _ question: String, model: ClaudeModel, now: Date, via transport: any ChatTransport,
        onEvent: @Sendable (Event) async -> Void
    ) async throws {
        let asked: JSONValue = ["role": "user", "content": [
            // 시각을 지시문에 넣으면 매번 앞부분이 달라져 캐시도 못 쓰고, 생각 블록 검사에도 걸린다.
            ["type": "text", "text": .string("<now>\(Self.clock(now))</now>")],
            ["type": "text", "text": .string(question)],
        ]]
        let body = try Self.body(model: model, messages: messages + [asked])
        let lines = try await open(body, via: transport)

        var reply = ReplyReader(model: model)
        do {
            for try await line in lines {
                if let text = try reply.read(line), !text.isEmpty { await onEvent(.text(text)) }
            }
        } catch {
            await onEvent(.cost(dollars: reply.dollars))
            throw error
        }
        await onEvent(.cost(dollars: reply.dollars))
        try Task.checkCancellation()

        guard reply.isComplete else { throw ChatError.connectionLost }
        switch reply.stopReason {
        case "end_turn", "stop_sequence": break
        case "refusal": throw ChatError.refused
        case "max_tokens", "model_context_window_exceeded": throw ChatError.cutOff
        default: throw ChatError.other("알 수 없는 종료 이유: \(reply.stopReason ?? "없음")")
        }
        messages += [asked, ["role": "assistant", "content": .array(reply.contentForHistory)]]
    }

    /// 답변이 시작되기 전의 일시적인 오류는 두 번까지 다시 해 본다.
    private func open(_ body: Data, via transport: any ChatTransport) async throws -> AsyncThrowingStream<String, any Error> {
        for wait in [1.0, 3.0] {
            do {
                return try await transport.lines(for: body)
            } catch let error as ChatError where error.isTemporary {
                var seconds = wait
                if case .rateLimited(let asked?) = error { seconds = max(wait, asked) }
                guard seconds <= 10 else { throw error }
                try await pause(seconds)
            }
        }
        return try await transport.lines(for: body)
    }

    static func body(model: ClaudeModel, messages: [JSONValue]) throws -> Data {
        let request: JSONValue = [
            "model": .string(model.rawValue),
            "max_tokens": 16000,
            "stream": true,
            "system": .string(instructions),
            // 비서는 빨리 답하는 것이 중요하므로 짧게 생각하게 한다.
            "output_config": ["effort": "low"],
            "cache_control": ["type": "ephemeral"],
            // 안전 검사가 거절하면 Anthropic이 권하는 다른 모델이 이어서 답하게 한다.
            "fallbacks": "default",
            "messages": .array(messages),
        ]
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(request)
    }

    private static func clock(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeZone(separator: .colon))
            + " " + TimeZone.current.identifier
    }
}
