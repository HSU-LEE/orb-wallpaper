import Foundation

/// 요청을 보내고 답변을 줄 단위로 받는 통로.
public protocol ChatTransport: Sendable {
    func lines(for body: Data) async throws -> AsyncThrowingStream<String, any Error>
}

/// 대화 하나. 지금까지 오간 말을 기억하고 다음 질문에 함께 보낸다.
public actor Conversation {
    public enum Event: Equatable, Sendable {
        case text(String)
        case searchingWeb
        /// 이번 요청에 든 돈의 어림값. 답변이 실패하거나 중단돼도 그때까지 쓴 만큼 알린다.
        case cost(dollars: Double)
    }

    /// 도구를 쓰느라 질문 하나에 요청을 보낼 수 있는 횟수. 같은 일을 끝없이 되풀이하지 않게 한다.
    private static let mostRounds = 25

    private let pause: @Sendable (Double) async throws -> Void
    private(set) var history: [JSONValue] = []
    private var serviceID: String?

    public init() {
        self.init { try await Task.sleep(for: .seconds($0)) }
    }

    init(pause: @escaping @Sendable (Double) async throws -> Void) {
        self.pause = pause
    }

    /// 답변이 끝까지 오면 돌아온다. 실패하면 질문도 기억에서 빼서 대화를 묻기 전으로 되돌린다.
    public func ask(
        _ question: String, now: Date, memory: [String] = [], of service: any Service, via transport: any ChatTransport,
        onEvent: @Sendable (Event) async -> Void,
        runTool: @Sendable (ToolCall) async -> ToolResult
    ) async throws {
        // 다른 서비스가 쓴 답변은 모양이 달라 이어 붙일 수 없다.
        if serviceID != service.id { (history, serviceID) = ([], service.id) }
        var context = "<now>\(Self.clock(now))</now>"
        // 기억은 대화를 시작할 때 한 번만 알려 준다. 그 뒤에 기억한 것은 대화 안에 이미 있다.
        if history.isEmpty, !memory.isEmpty { context += "\n<memory>\n\(memory.joined(separator: "\n"))\n</memory>" }
        var turn = [service.question(question, context: context)]

        for _ in 0..<Self.mostRounds {
            let reply = try await receive(service.body(history: history + turn), from: service, via: transport, onEvent: onEvent)
            let outcome = try reply.outcome()
            turn += reply.history
            switch outcome {
            case .finished:
                history += turn
                return
            case .paused:
                continue
            case .needs(let calls):
                var results: [(call: ToolCall, result: ToolResult)] = []
                for call in calls {
                    results.append((call, await runTool(call)))
                    try Task.checkCancellation()
                }
                turn += service.answers(results)
            }
        }
        throw ChatError.other("일을 끝내지 못하고 같은 과정을 되풀이해서 멈췄습니다.")
    }

    private func receive(
        _ body: Data, from service: any Service, via transport: any ChatTransport, onEvent: @Sendable (Event) async -> Void
    ) async throws -> any ReplyReading {
        let lines = try await open(body, via: transport)
        var reply = service.makeReader()
        do {
            for try await line in lines {
                switch try reply.read(line) {
                case .text(let text): await onEvent(.text(text))
                case .searchingWeb: await onEvent(.searchingWeb)
                case nil: break
                }
            }
        } catch {
            await onEvent(.cost(dollars: reply.dollars))
            throw error
        }
        await onEvent(.cost(dollars: reply.dollars))
        try Task.checkCancellation()
        return reply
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

    private static func clock(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeZone(separator: .colon))
            + " " + date.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "en_US"))) + " " + TimeZone.current.identifier
    }
}
