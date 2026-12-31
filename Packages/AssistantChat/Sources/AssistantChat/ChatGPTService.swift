import Foundation

/// ChatGPT 구독으로 쓰는 OpenAI의 Responses API.
public struct ChatGPTService: Service {
    public static let defaultModel = "gpt-6.2-sol"

    let model: String

    public init(model: String) { self.model = model }

    public var id: String { "chatgpt" }

    public func question(_ text: String, context: String) -> JSONValue {
        ["role": "user", "content": [
            ["type": "input_text", "text": .string(context)],
            ["type": "input_text", "text": .string(text)],
        ]]
    }

    static let tools: JSONValue = .array(DeskTool.allCases.map { tool in
        [
            "type": "function", "name": .string(tool.rawValue), "description": .string(tool.description),
            "parameters": tool.schema, "strict": true,
        ]
    } + [["type": "web_search"]])

    public func body(history: [JSONValue]) throws -> Data {
        // 구독으로 쓸 때는 store가 false, stream이 true여야 하고, 답변 길이 제한은 넣을 수 없다.
        let request: JSONValue = [
            "model": .string(model),
            "instructions": .string(Instructions.text),
            "input": .array(history),
            "tools": Self.tools,
            "reasoning": ["effort": "low"],
            "store": false,
            "stream": true,
        ]
        return try request.encoded()
    }

    public func makeReader() -> any ReplyReading { ChatGPTReader() }

    public func answers(_ results: [(call: ToolCall, result: ToolResult)]) -> [JSONValue] {
        results.map { call, result -> JSONValue in
            let text = result.isError ? "오류: \(result.text)" : result.text
            let output: JSONValue = result.image.map { image in
                [
                    ["type": "input_text", "text": .string(text)],
                    ["type": "input_image", "image_url": .string("data:image/jpeg;base64,\(image.base64EncodedString())")],
                ]
            } ?? .string(text)
            return ["type": "function_call_output", "call_id": .string(call.id), "output": output]
        }
    }

    public func error(status: Int, body: Data, retryAfter: Double?) -> ChatError {
        let json = try? JSONDecoder().decode(JSONValue.self, from: body)
        if let known = Self.known(json?["error"]?["code"]?.string) { return known }
        // 구독 쪽 오류는 {"detail": "..."} 모양으로 오기도 한다.
        let detail = json?["error"]?["message"]?.string ?? json?["detail"]?.string ?? "HTTP \(status)"
        return switch status {
        case 401: .signedOut
        case 403: .forbidden(detail)
        case 404: .modelUnavailable
        case 413: .tooLong
        case 429: .rateLimited(retryAfter: retryAfter)
        case 500...: .serverBusy
        default: .other(detail)
        }
    }

    static func known(_ code: String?) -> ChatError? {
        switch code {
        case "subscription_sharing_usage_limit_exceeded": .planLimit
        case "subscription_sharing_user_not_eligible", "subscription_sharing_route_not_supported": .planNotEligible
        case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable",
             "server_is_overloaded", "server_error": .serverBusy
        case "subscription_sharing_invalid_user": .signedOut
        case "model_not_found": .modelUnavailable
        case "context_length_exceeded": .tooLong
        case "rate_limit_exceeded", "slow_down": .rateLimited(retryAfter: nil)
        default: nil
        }
    }
}

struct ChatGPTReader: ReplyReading {
    /// 완성된 순서대로 모은 항목들. 생각, 도구 부탁, 답변이 모두 들어 있고 그대로 돌려보내야 한다.
    private(set) var history: [JSONValue] = []
    private var isComplete = false
    private var wasCutOff = false
    private var wasRefused = false

    let dollars = 0.0

    mutating func read(_ line: String) throws -> ReplyUpdate? {
        guard line.hasPrefix("data:") else { return nil }
        let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if data == "[DONE]" { return nil }
        let event = try JSONValue.decoded(data)

        switch event["type"]?.string {
        case "response.output_text.delta":
            return event["delta"]?.string.flatMap { $0.isEmpty ? nil : .text($0) }
        case "response.output_item.added":
            return event["item"]?["type"] == "web_search_call" ? .searchingWeb : nil
        case "response.output_item.done":
            guard let item = event["item"] else { return nil }
            history.append(item)
            if item["content"]?.array?.contains(where: { $0["type"] == "refusal" }) == true { wasRefused = true }
        case "response.completed":
            isComplete = true
        case "response.incomplete":
            if event["response"]?["incomplete_details"]?["reason"] == "content_filter" { wasRefused = true } else { wasCutOff = true }
        case "response.failed":
            throw Self.failure(event["response"]?["error"])
        case "error":
            // 오류가 안에 싸여 오기도 하고 바로 오기도 한다.
            throw Self.failure(event["error"] ?? event)
        default:
            break
        }
        return nil
    }

    private static func failure(_ error: JSONValue?) -> ChatError {
        ChatGPTService.known(error?["code"]?.string) ?? .other(error?["message"]?.string ?? "알 수 없는 오류")
    }

    func outcome() throws -> ReplyOutcome {
        if wasRefused { throw ChatError.refused }
        if wasCutOff { throw ChatError.cutOff }
        guard isComplete else { throw ChatError.connectionLost }
        let calls = try history.filter { $0["type"] == "function_call" }.map { item in
            ToolCall(
                id: item["call_id"]?.string ?? "", name: item["name"]?.string ?? "",
                input: try JSONValue.decoded(item["arguments"]?.string ?? "{}")
            )
        }
        return calls.isEmpty ? .finished : .needs(calls)
    }
}
