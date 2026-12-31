import Foundation

/// Anthropic의 Messages API.
public struct ClaudeService: Service {
    let model: ClaudeModel

    public init(model: ClaudeModel) { self.model = model }

    public var id: String { "claude" }

    public func question(_ text: String, context: String) -> JSONValue {
        ["role": "user", "content": [
            // 시각을 지시문에 넣으면 매번 앞부분이 달라져 캐시도 못 쓰고, 생각 블록 검사에도 걸린다.
            ["type": "text", "text": .string(context)],
            ["type": "text", "text": .string(text)],
        ]]
    }

    static let tools: JSONValue = .array(DeskTool.allCases.map { tool in
        ["name": .string(tool.rawValue), "description": .string(tool.description), "input_schema": tool.schema]
    } + [
        // direct: 검색 결과를 코드로 거르는 과정을 빼서 빠르고 단순하게 한다.
        ["type": "web_search_20260318", "name": "web_search", "max_uses": 5, "allowed_callers": ["direct"]],
    ])

    public func body(history: [JSONValue]) throws -> Data {
        let request: JSONValue = [
            "model": .string(model.rawValue),
            "max_tokens": 16000,
            "stream": true,
            "system": .string(Instructions.text),
            "tools": Self.tools,
            // 비서는 빨리 답하는 것이 중요하므로 짧게 생각하게 한다.
            "output_config": ["effort": "low"],
            "cache_control": ["type": "ephemeral"],
            // 안전 검사가 거절하면 Anthropic이 권하는 다른 모델이 이어서 답하게 한다.
            "fallbacks": "default",
            "messages": .array(history),
        ]
        return try request.encoded()
    }

    public func makeReader() -> any ReplyReading { ClaudeReader(model: model) }

    public func error(status: Int, body: Data, retryAfter: Double?) -> ChatError {
        .claude(status: status, body: body, retryAfter: retryAfter)
    }

    public func answers(_ results: [(call: ToolCall, result: ToolResult)]) -> [JSONValue] {
        // 결과는 메시지 하나에 모아 보내고 다른 글을 섞지 않아야 한다.
        [["role": "user", "content": .array(results.map { call, result in
            [
                "type": "tool_result", "tool_use_id": .string(call.id),
                "content": Self.content(result), "is_error": .bool(result.isError),
            ]
        })]]
    }
}

private extension ClaudeService {
    static func content(_ result: ToolResult) -> JSONValue {
        guard let image = result.image else { return .string(result.text) }
        return [
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": .string(image.base64EncodedString())]],
            ["type": "text", "text": .string(result.text)],
        ]
    }
}

struct ClaudeReader: ReplyReading {
    private(set) var blocks: [JSONValue] = []
    /// 도구에 넣을 값은 JSON 글자 조각으로 온다. 블록이 끝나면 합쳐 읽는다.
    private var inputs: [Int: String] = [:]
    private var stopReason: String?
    private var isComplete = false
    private var usage: JSONValue = [:]
    private let requestedModel: String
    private var servedModel: String

    init(model: ClaudeModel) {
        requestedModel = model.rawValue
        servedModel = model.rawValue
    }

    mutating func read(_ line: String) throws -> ReplyUpdate? {
        // `event:` 줄에 있는 이름은 `data:` 안에도 들어 있으므로 `data:` 줄만 읽으면 된다.
        guard line.hasPrefix("data:") else { return nil }
        let event = try JSONValue.decoded(line.dropFirst(5))

        switch event["type"]?.string {
        case "message_start":
            servedModel = event["message"]?["model"]?.string ?? servedModel
            merge(event["message"]?["usage"])
        case "content_block_start":
            guard let block = event["content_block"] else { return nil }
            blocks.append(block)
            switch block["type"] {
            case "fallback": servedModel = block["to"]?["model"]?.string ?? servedModel
            case "server_tool_use": return .searchingWeb
            case "text": return block["text"]?.string.flatMap(Self.update)
            default: break
            }
        case "content_block_delta":
            return append(event["delta"], to: event["index"]?.int)
        case "content_block_stop":
            if let index = event["index"]?.int, let input = inputs.removeValue(forKey: index), !input.isEmpty {
                blocks[index]["input"] = try JSONValue.decoded(input)
            }
        case "message_delta":
            stopReason = event["delta"]?["stop_reason"]?.string ?? stopReason
            merge(event["usage"])
        case "message_stop":
            isComplete = true
        case "error":
            throw ChatError.inStream(event["error"])
        default:
            break // ping, 그리고 나중에 생길 새 이벤트
        }
        return nil
    }

    private static func update(_ text: String) -> ReplyUpdate? { text.isEmpty ? nil : .text(text) }

    private mutating func append(_ delta: JSONValue?, to index: Int?) -> ReplyUpdate? {
        guard let delta, let index, blocks.indices.contains(index) else { return nil }
        func extend(_ key: String) -> String {
            let piece = delta[key]?.string ?? ""
            blocks[index][key] = .string((blocks[index][key]?.string ?? "") + piece)
            return piece
        }
        switch delta["type"]?.string {
        case "text_delta": return Self.update(extend("text"))
        case "thinking_delta": _ = extend("thinking")
        case "signature_delta": _ = extend("signature")
        case "input_json_delta": inputs[index, default: ""] += delta["partial_json"]?.string ?? ""
        case "citations_delta":
            if let citation = delta["citation"] {
                blocks[index]["citations"] = .array((blocks[index]["citations"]?.array ?? []) + [citation])
            }
        default: break
        }
        return nil
    }

    private mutating func merge(_ newer: JSONValue?) {
        guard case .object(let old) = usage, case .object(let new)? = newer else { return }
        usage = .object(old.merging(new) { $1 })
    }

    func outcome() throws -> ReplyOutcome {
        guard isComplete else { throw ChatError.connectionLost }
        switch stopReason {
        case "end_turn", "stop_sequence": return .finished
        case "pause_turn": return .paused
        case "tool_use":
            return .needs(blocks.filter { $0["type"] == "tool_use" }.map {
                ToolCall(id: $0["id"]?.string ?? "", name: $0["name"]?.string ?? "", input: $0["input"] ?? [:])
            })
        case "refusal": throw ChatError.refused
        case "max_tokens", "model_context_window_exceeded": throw ChatError.cutOff
        default: throw ChatError.other("알 수 없는 종료 이유: \(stopReason ?? "없음")")
        }
    }

    /// 받은 그대로 보내는 것이 원칙이다. 예외는 답변 도중 예비 모델로 넘어간 경우로,
    /// 넘어가기 전의 것은 글과 짝이 맞는 웹 검색만 남기고, 넘어간 자리를 나타내는 블록은 그대로 둔다.
    var history: [JSONValue] {
        [["role": "assistant", "content": .array(content)]]
    }

    private var content: [JSONValue] {
        guard let boundary = blocks.lastIndex(where: { $0["type"] == "fallback" }) else { return blocks }
        let answered = Set(blocks.compactMap { $0["tool_use_id"]?.string })
        return blocks.enumerated().filter { index, block in
            if index >= boundary { return true }
            switch block["type"] {
            case "text", "fallback", "web_search_tool_result": return true
            case "server_tool_use": return answered.contains(block["id"]?.string ?? "")
            default: return false
            }
        }.map(\.element)
    }

    /// 여러 모델이 나눠 답했으면 시도마다 그 모델의 값으로 셈한다.
    var dollars: Double {
        let searches = Double(usage["server_tool_use"]?["web_search_requests"]?.int ?? 0) * Price.webSearch
        guard let attempts = usage["iterations"]?.array, !attempts.isEmpty else {
            return Price.of(servedModel).dollars(for: usage) + searches
        }
        return attempts.reduce(searches) { sum, attempt in
            let guess = attempt["type"] == "fallback_message" ? servedModel : requestedModel
            return sum + Price.of(attempt["model"]?.string ?? guess).dollars(for: attempt)
        }
    }
}
