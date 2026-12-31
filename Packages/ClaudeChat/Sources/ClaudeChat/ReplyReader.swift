import Foundation

/// 스트리밍으로 조각조각 오는 답변을 한 줄씩 읽어 모은다.
struct ReplyReader {
    private(set) var blocks: [JSONValue] = []
    private(set) var stopReason: String?
    private(set) var isComplete = false
    private var usage: JSONValue = [:]
    private let requestedModel: String
    private var servedModel: String

    init(model: ClaudeModel) {
        requestedModel = model.rawValue
        servedModel = model.rawValue
    }

    /// 새로 보여 줄 글자가 있으면 돌려준다.
    mutating func read(_ line: String) throws -> String? {
        // `event:` 줄에 있는 이름은 `data:` 안에도 들어 있으므로 `data:` 줄만 읽으면 된다.
        guard line.hasPrefix("data:") else { return nil }
        let event = try JSONDecoder().decode(JSONValue.self, from: Data(line.dropFirst(5).utf8))

        switch event["type"]?.string {
        case "message_start":
            servedModel = event["message"]?["model"]?.string ?? servedModel
            merge(event["message"]?["usage"])
        case "content_block_start":
            guard let block = event["content_block"] else { return nil }
            blocks.append(block)
            if block["type"] == "fallback" { servedModel = block["to"]?["model"]?.string ?? servedModel }
            return block["type"] == "text" ? block["text"]?.string : nil
        case "content_block_delta":
            return append(event["delta"], to: event["index"]?.int)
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

    private mutating func append(_ delta: JSONValue?, to index: Int?) -> String? {
        guard let delta, let index, blocks.indices.contains(index) else { return nil }
        func extend(_ key: String) -> String {
            let piece = delta[key]?.string ?? ""
            blocks[index][key] = .string((blocks[index][key]?.string ?? "") + piece)
            return piece
        }
        switch delta["type"]?.string {
        case "text_delta": return extend("text")
        case "thinking_delta": _ = extend("thinking")
        case "signature_delta": _ = extend("signature")
        default: break
        }
        return nil
    }

    private mutating func merge(_ newer: JSONValue?) {
        guard case .object(let old) = usage, case .object(let new)? = newer else { return }
        usage = .object(old.merging(new) { $1 })
    }

    /// 다음 요청에 돌려보낼 답변.
    ///
    /// 받은 그대로 보내는 것이 원칙이다. 예외는 답변 도중 예비 모델로 넘어간 경우로,
    /// 넘어가기 전의 생각 블록은 빼고 넘어간 자리를 나타내는 블록은 남겨야 한다.
    var contentForHistory: [JSONValue] {
        guard let boundary = blocks.lastIndex(where: { $0["type"] == "fallback" }) else { return blocks }
        return blocks.enumerated().filter { index, block in
            index >= boundary || block["type"] == "text" || block["type"] == "fallback"
        }.map(\.element)
    }

    /// 여러 모델이 나눠 답했으면 시도마다 그 모델의 값으로 셈한다.
    var dollars: Double {
        guard let attempts = usage["iterations"]?.array, !attempts.isEmpty else {
            return Price.of(servedModel).dollars(for: usage)
        }
        return attempts.reduce(0) { sum, attempt in
            let guess = attempt["type"] == "fallback_message" ? servedModel : requestedModel
            return sum + Price.of(attempt["model"]?.string ?? guess).dollars(for: attempt)
        }
    }
}
