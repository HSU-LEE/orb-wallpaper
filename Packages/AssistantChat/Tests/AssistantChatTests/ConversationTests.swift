import Foundation
import Testing
@testable import AssistantChat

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
    var calls: [ToolCall] = []
    func run(_ call: ToolCall) -> ToolResult {
        calls.append(call)
        return ToolResult("결과 \(calls.count)")
    }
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
    try await conversation.ask(
        question, now: Date(timeIntervalSince1970: 0), of: ClaudeService(model: .opus), via: transport,
        onEvent: { await log.add($0) }, runTool: { await log.run($0) }
    )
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
    #expect(await conversation.history.isEmpty)
    #expect(await log.dollars > 0)
}

@Test func lostConnectionIsNotAnAnswer() async throws {
    let conversation = Conversation()
    await #expect(throws: ChatError.connectionLost) {
        try await ask(conversation, via: FakeTransport(.success(Array(thinkingAndText.prefix(9)))))
    }
    #expect(await conversation.history.isEmpty)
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
    var reader = ClaudeReader(model: .opus)
    let blocks = [
        #"{"type":"thinking","thinking":"","signature":"old"}"#, #"{"type":"text","text":"앞"}"#,
        #"{"type":"fallback","from":{"model":"claude-opus-5-6"},"to":{"model":"claude-opus-4-8"}}"#,
        #"{"type":"thinking","thinking":"","signature":"new"}"#, #"{"type":"text","text":"뒤"}"#,
    ]
    for (index, block) in blocks.enumerated() {
        _ = try reader.read(#"data: {"type":"content_block_start","index":\#(index),"content_block":\#(block)}"#)
    }
    #expect(reader.history[0]["content"]?.array == Array(reader.blocks.dropFirst()))
}

@Test func everyAttemptIsPaidFor() throws {
    var reader = ClaudeReader(model: .opus)
    _ = try reader.read(#"data: {"type":"message_start","message":{"model":"claude-opus-4-8","usage":{"input_tokens":1}}}"#)
    _ = try reader.read(#"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":1,"iterations":[{"type":"message","input_tokens":1000000,"output_tokens":0},{"type":"fallback_message","input_tokens":1000000,"output_tokens":0}]}}"#)
    #expect(reader.dollars == 4 + 5)
}

@Test func httpErrorsBecomeReasons() {
    let body = Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"credit balance is too low"}}"#.utf8)
    #expect(ChatError.claude(status: 401, body: body) == .badKey)
    #expect(ChatError.claude(status: 529, body: Data()) == .serverBusy)
    #expect(ChatError.claude(status: 400, body: body).message.contains("credit balance is too low"))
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

private func event(_ json: String) -> String { "data: " + json }

private let toolRequest = [
    event(#"{"type":"message_start","message":{"model":"claude-opus-5-6","usage":{"input_tokens":10}}}"#),
    event(#"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t1","name":"open_app","input":{}}}"#),
    event(#"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"name\":"}}"#),
    event(#"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"\"사파리\"}"}}"#),
    event(#"{"type":"content_block_stop","index":0}"#),
    event(#"{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"t2","name":"find_files","input":{}}}"#),
    event(#"{"type":"content_block_stop","index":1}"#),
    event(#"{"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":10}}"#),
    event(#"{"type":"message_stop"}"#),
]

@Test func toolResultsGoBackTogether() async throws {
    let transport = FakeTransport(.success(toolRequest), .success(thinkingAndText)), log = Log()
    let conversation = Conversation()
    try await ask(conversation, via: transport, log: log)

    #expect(await log.calls == [
        ToolCall(id: "t1", name: "open_app", input: ["name": "사파리"]), ToolCall(id: "t2", name: "find_files", input: [:]),
    ])
    let messages = await transport.requests[1]["messages"]!.array!
    #expect(messages.count == 3)
    #expect(messages[1]["content"]?.array?.first?["input"] == ["name": "사파리"])
    #expect(messages[2]["content"] == [
        ["type": "tool_result", "tool_use_id": "t1", "content": "결과 1", "is_error": false],
        ["type": "tool_result", "tool_use_id": "t2", "content": "결과 2", "is_error": false],
    ])
    #expect(await conversation.history.count == 4)
}

@Test func endlessToolUseStops() async throws {
    actor Endless: ChatTransport {
        func lines(for body: Data) -> AsyncThrowingStream<String, any Error> {
            AsyncThrowingStream { stream in toolRequest.forEach { stream.yield($0) }; stream.finish() }
        }
    }
    let conversation = Conversation()
    await #expect(throws: ChatError.self) {
        try await conversation.ask("?", now: .now, of: ClaudeService(model: .opus), via: Endless(), onEvent: { _ in }, runTool: { _ in ToolResult("") })
    }
    #expect(await conversation.history.isEmpty)
}

@Test func webSearchIsKeptAndPaidFor() throws {
    var reader = ClaudeReader(model: .opus)
    var updates: [ReplyUpdate?] = []
    for json in [
        #"{"type":"content_block_start","index":0,"content_block":{"type":"server_tool_use","id":"s1","name":"web_search","input":{}}}"#,
        #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"query\":\"날씨\"}"}}"#,
        #"{"type":"content_block_stop","index":0}"#,
        #"{"type":"content_block_start","index":1,"content_block":{"type":"web_search_tool_result","tool_use_id":"s1","content":[{"type":"web_search_result","encrypted_content":"zzz"}]}}"#,
        #"{"type":"content_block_start","index":2,"content_block":{"type":"text","text":"","citations":[]}}"#,
        #"{"type":"content_block_delta","index":2,"delta":{"type":"citations_delta","citation":{"encrypted_index":"q"}}}"#,
        #"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"server_tool_use":{"web_search_requests":2}}}"#,
        #"{"type":"message_stop"}"#,
    ] { updates.append(try reader.read(event(json))) }

    #expect(updates.first == .searchingWeb)
    #expect(reader.blocks[0]["input"] == ["query": "날씨"])
    #expect(reader.blocks[1]["content"]?.array?.first?["encrypted_content"] == "zzz")
    #expect(reader.blocks[2]["citations"] == [["encrypted_index": "q"]])
    #expect(reader.dollars == 0.02)
}

@Test func timesFromTheModelAreChecked() throws {
    let seoul = TimeZone(identifier: "Asia/Seoul")!
    func span(_ start: String, _ end: String) throws -> TimeSpan {
        try TimeSpan(["start": .string(start), "end": .string(end)], from: "start", to: "end", longestDays: 62, timeZone: seoul)
    }
    let hour = try span("2026-12-31T15:00", "2026-12-31T16:00:00")
    #expect(hour.end.timeIntervalSince(hour.start) == 3600)
    #expect(hour.start == Date(timeIntervalSince1970: 1_798_696_800))
    for (start, end) in [("내일", "2026-12-31"), ("2026-12-31T16:00", "2026-12-31T15:00"), ("2026-01-01", "2026-12-31"), ("2026-02-31T10:00", "2026-03-04T10:00")] {
        #expect(throws: BadInput.self) { try span(start, end) }
    }
}

@Test func memoryIsToldOnceAtTheStart() async throws {
    let transport = FakeTransport(.success(thinkingAndText), .success(thinkingAndText))
    let conversation = Conversation()
    for question in ["안녕", "또 안녕"] {
        try await conversation.ask(
            question, now: .now, memory: ["사용자의 이름은 민수다."], of: ClaudeService(model: .opus), via: transport,
            onEvent: { _ in }, runTool: { _ in ToolResult("") }
        )
    }
    let messages = await transport.requests[1]["messages"]!.array!
    func context(_ message: JSONValue) -> String { message["content"]?.array?.first?["text"]?.string ?? "" }
    #expect(context(messages[0]).contains("민수"))
    #expect(!context(messages[2]).contains("민수"))
}

@Test func everyToolIsDescribedForBothServices() throws {
    for tool in DeskTool.allCases {
        #expect(!tool.description.isEmpty)
        #expect(tool.schema["additionalProperties"] == false)
    }
    #expect(ClaudeService.tools.array?.count == DeskTool.allCases.count + 1)
    #expect(ChatGPTService.tools.array?.count == DeskTool.allCases.count + 1)
}

@Test func whatCannotBeUndoneNeedsPermission() {
    #expect(Set(DeskTool.allCases.filter(\.isSensitive)) == [.addCalendarEvent, .readFile, .writeFile, .moveToTrash, .openItem, .lookAtScreen, .lookThroughCamera, .runCommand])
}

@Test func picturesReachBothServices() {
    let results = [(call: ToolCall(id: "1", name: "look_at_screen", input: [:]), result: ToolResult("화면", image: Data([1, 2, 3])))]
    let claude = ClaudeService(model: .opus).answers(results)[0]["content"]?.array?[0]["content"]?.array
    #expect(claude?[0]["source"]?["data"] == "AQID")
    #expect(claude?[1]["text"] == "화면")
    let chatGPT = ChatGPTService(model: "m").answers(results)[0]["output"]?.array
    #expect(chatGPT?[1]["image_url"] == "data:image/jpeg;base64,AQID")
}
