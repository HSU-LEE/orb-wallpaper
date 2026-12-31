import Foundation
import Testing
@testable import ClaudeChat

/// 준비한 답을 차례로 돌려주고 받은 요청을 적어 둔다.
private actor FakeTransport: ChatTransport {
    private var replies: [Result<[String], ChatError>]
    private let endsWith: ChatError?
    private(set) var requests: [JSONValue] = []

    init(_ replies: Result<[String], ChatError>..., endsWith: ChatError? = nil) {
        self.replies = replies
        self.endsWith = endsWith
    }

    func lines(for body: Data) async throws -> AsyncThrowingStream<String, any Error> {
        requests.append(try JSONDecoder().decode(JSONValue.self, from: body))
        let lines = try replies.removeFirst().get()
        let failure = endsWith
        return AsyncThrowingStream { stream in
            lines.forEach { stream.yield($0) }
            stream.finish(throwing: failure)
        }
    }
}

private actor Log {
    var events: [Conversation.Event] = []
    var pauses: [Double] = []
    func add(_ event: Conversation.Event) { events.append(event) }
    func addPause(_ seconds: Double) { pauses.append(seconds) }
    var text: String { events.map { if case .text(let text) = $0 { text } else { "" } }.joined() }
    var dollars: Double { events.reduce(0) { if case .cost(let dollars) = $1 { $0 + dollars } else { $0 } } }
}

private let thinkingAndText = [
    #"event: message_start"#,
    #"data: {"type":"message_start","message":{"id":"msg_1","model":"claude-opus-5-6","content":[],"usage":{"input_tokens":1000,"output_tokens":1}}}"#,
    #"data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
    #"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":""}}"#,
    #"data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"abc123"}}"#,
    #"data: {"type":"content_block_stop","index":0}"#,
    #"data: {"type":"ping"}"#,
    #"data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
    #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"안녕"}}"#,
    #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"하세요"}}"#,
    #"data: {"type":"content_block_stop","index":1}"#,
    #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":100}}"#,
    #"data: {"type":"message_stop"}"#,
]

private func ending(_ reason: String) -> [String] {
    thinkingAndText.map { $0.replacingOccurrences(of: "end_turn", with: reason) }
}

private func ask(_ conversation: Conversation, _ question: String = "안녕", via transport: FakeTransport, log: Log = Log()) async throws {
    try await conversation.ask(question, model: .opus, now: Date(timeIntervalSince1970: 0), via: transport) { await log.add($0) }
}

@Test func replyArrivesInPieces() async throws {
    let log = Log()
    try await ask(Conversation(), via: FakeTransport(.success(thinkingAndText)), log: log)
    #expect(await log.events.prefix(2) == [.text("안녕"), .text("하세요")])
    // 입력 1,000토큰 × $4 + 출력 100토큰 × $20, 100만 토큰당
    #expect(abs(await log.dollars - 0.006) < 1e-9)
}

/// 앞서 보낸 내용은 한 글자도 바뀌면 안 된다. 생각 블록 검사에 걸려 오류가 난다.
@Test func nextQuestionCarriesHistoryUnchanged() async throws {
    let conversation = Conversation()
    let transport = FakeTransport(.success(thinkingAndText), .success(thinkingAndText))
    try await ask(conversation, via: transport)
    try await ask(conversation, "또 안녕", via: transport)

    let requests = await transport.requests
    let first = requests[0]["messages"]!.array!, second = requests[1]["messages"]!.array!
    #expect(second.count == 3)
    #expect(second[0] == first[0])
    #expect(second[1] == ["role": "assistant", "content": [
        ["type": "thinking", "thinking": "", "signature": "abc123"],
        ["type": "text", "text": "안녕하세요"],
    ]])
    #expect(requests[0]["system"] == requests[1]["system"])
}

@Test func requestHasWhatTheModelNeeds() async throws {
    let transport = FakeTransport(.success(thinkingAndText))
    try await ask(Conversation(), via: transport)
    let request = await transport.requests[0]
    #expect(request["model"] == "claude-opus-5-6")
    #expect(request["stream"] == true)
    #expect(request["output_config"] == ["effort": "low"])
    #expect(request["thinking"] == nil) // 5.6 모델은 생각을 끌 수 없어서 아예 보내지 않는다
}

@Test(arguments: [("refusal", ChatError.refused), ("max_tokens", .cutOff)])
func unfinishedReplyIsForgotten(_ reason: String, _ expected: ChatError) async throws {
    let conversation = Conversation(), log = Log()
    await #expect(throws: expected) {
        try await ask(conversation, via: FakeTransport(.success(ending(reason))), log: log)
    }
    #expect(await conversation.messages.isEmpty)
    #expect(await log.dollars > 0)
}

@Test func lostConnectionIsNotAnAnswer() async throws {
    let conversation = Conversation()
    await #expect(throws: ChatError.connectionLost) {
        try await ask(conversation, via: FakeTransport(.success(Array(thinkingAndText.prefix(9)))))
    }
    #expect(await conversation.messages.isEmpty)
}

@Test func errorInsideTheStreamStopsTheReply() async throws {
    let lines = thinkingAndText.prefix(9) + [#"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#]
    await #expect(throws: ChatError.serverBusy) {
        try await ask(Conversation(), via: FakeTransport(.success(Array(lines))))
    }
}

@Test func busyServerIsTriedAgain() async throws {
    let log = Log()
    let conversation = Conversation { await log.addPause($0) }
    let transport = FakeTransport(.failure(.serverBusy), .failure(.rateLimited(retryAfter: 5)), .success(thinkingAndText))
    try await ask(conversation, via: transport, log: log)
    #expect(await log.pauses == [1, 5])
    #expect(await log.text == "안녕하세요")
}

@Test func wrongKeyIsNotTriedAgain() async throws {
    let transport = FakeTransport(.failure(.badKey), .success(thinkingAndText))
    await #expect(throws: ChatError.badKey) { try await ask(Conversation(), via: transport) }
    #expect(await transport.requests.count == 1)
}

@Test func longWaitIsReportedInsteadOfWaited() async throws {
    let transport = FakeTransport(.failure(.rateLimited(retryAfter: 60)))
    await #expect(throws: ChatError.rateLimited(retryAfter: 60)) { try await ask(Conversation(), via: transport) }
}

@Test func thinkingBeforeAFallbackIsDropped() throws {
    var reader = ReplyReader(model: .opus)
    let blocks = [
        #"{"type":"thinking","thinking":"","signature":"old"}"#, #"{"type":"text","text":"앞"}"#,
        #"{"type":"fallback","from":{"model":"claude-opus-5-6"},"to":{"model":"claude-opus-4-8"}}"#,
        #"{"type":"thinking","thinking":"","signature":"new"}"#, #"{"type":"text","text":"뒤"}"#,
    ]
    for (index, block) in blocks.enumerated() {
        _ = try reader.read(#"data: {"type":"content_block_start","index":\#(index),"content_block":\#(block)}"#)
    }
    #expect(reader.contentForHistory == Array(reader.blocks.dropFirst()))
}

@Test func everyAttemptIsPaidFor() throws {
    var reader = ReplyReader(model: .opus)
    _ = try reader.read(#"data: {"type":"message_start","message":{"model":"claude-opus-4-8","usage":{"input_tokens":1}}}"#)
    _ = try reader.read(#"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":1,"iterations":[{"type":"message","input_tokens":1000000,"output_tokens":0},{"type":"fallback_message","input_tokens":1000000,"output_tokens":0}]}}"#)
    #expect(reader.dollars == 4 + 5)
}

@Test func httpErrorsBecomeReasons() {
    let body = Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"credit balance is too low"}}"#.utf8)
    #expect(ChatError.http(status: 401, body: body) == .badKey)
    #expect(ChatError.http(status: 529, body: Data()) == .serverBusy)
    #expect(ChatError.http(status: 400, body: body).message.contains("credit balance is too low"))
}

@Test func spendingStartsOverEachMonth() {
    let december = Date(timeIntervalSince1970: 1_797_000_000), february = december.addingTimeInterval(60 * 86400)
    var spending = Spending()
    spending.add(1, at: december)
    spending.add(2, at: december)
    #expect(spending.dollars(at: december) == 3)
    #expect(spending.dollars(at: february) == 0)
    spending.add(0.5, at: february)
    #expect(spending.dollars(at: february) == 0.5)
}
