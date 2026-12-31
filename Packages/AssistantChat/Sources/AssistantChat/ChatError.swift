import Foundation

/// 대화가 멈춘 이유. `message`는 사용자에게 그대로 보여 준다.
public enum ChatError: Error, Equatable, Sendable {
    case noKey
    case badKey
    case billing
    case forbidden(String)
    case modelUnavailable
    case tooLong
    case rateLimited(retryAfter: Double?)
    case serverBusy
    case offline
    case connectionLost
    case refused
    case cutOff
    case limitReached(dollars: Double)
    case signedOut
    case planLimit
    case planNotEligible
    case other(String)

    public var message: String {
        switch self {
        case .noKey: "API 키가 없습니다. 설정에서 키를 넣어 주세요."
        case .badKey: "API 키가 맞지 않습니다. 설정에서 키를 확인해 주세요."
        case .billing: "Claude 계정의 결제에 문제가 있습니다. Claude Console에서 확인해 주세요."
        case .forbidden(let detail): "이 계정으로는 할 수 없는 요청입니다. \(detail)"
        case .modelUnavailable: "선택한 모델을 쓸 수 없습니다. 설정에서 다른 모델을 골라 주세요."
        case .tooLong: "대화가 너무 길어졌습니다. 새 대화를 시작해 주세요."
        case .rateLimited: "요청이 너무 많거나 계정의 사용 한도에 닿았습니다. 잠시 뒤에 다시 물어봐 주세요."
        case .serverBusy: "AI 서버가 붐빕니다. 잠시 뒤에 다시 물어봐 주세요."
        case .offline: "인터넷에 연결되어 있지 않습니다."
        case .connectionLost: "답변을 받는 중에 연결이 끊겼습니다. 다시 물어봐 주세요."
        case .refused: "안전 검사 때문에 답변이 멈췄습니다. 이 질문은 대화에서 뺐습니다."
        case .cutOff: "답변이 너무 길어 중간에 끊겼습니다. 이 질문은 대화에서 뺐습니다."
        case .limitReached(let dollars): "이번 달 한도 \(Spending.text(dollars))에 닿았습니다. 설정에서 한도를 바꿀 수 있습니다."
        case .signedOut: "ChatGPT에 로그인되어 있지 않습니다. 설정에서 로그인해 주세요."
        case .planLimit: "ChatGPT 요금제의 사용 한도에 닿았습니다. 한도가 풀린 뒤에 다시 물어봐 주세요."
        case .planNotEligible: "이 ChatGPT 계정이나 요금제로는 다른 앱에서 쓸 수 없습니다."
        case .other(let detail): "문제가 생겼습니다. \(detail)"
        }
    }

    /// 잠깐 기다렸다 다시 하면 될 만한 오류.
    var isTemporary: Bool {
        switch self {
        case .rateLimited, .serverBusy: true
        default: false
        }
    }

    /// 200이 아닌 HTTP 응답을 옮긴다.
    static func claude(status: Int, body: Data, retryAfter: Double? = nil) -> ChatError {
        let error = (try? JSONDecoder().decode(JSONValue.self, from: body))?["error"]
        let detail = error?["message"]?.string ?? "HTTP \(status)"
        return switch status {
        case 401: .badKey
        case 402: .billing
        case 403: .forbidden(detail)
        case 404: .modelUnavailable
        case 413: .tooLong
        case 429: .rateLimited(retryAfter: retryAfter)
        case 500...: .serverBusy
        default: .other(detail)
        }
    }

    /// 답변을 받는 도중 스트림 안으로 들어온 오류. 이때는 HTTP 상태가 이미 200이라 종류로 구별한다.
    static func inStream(_ error: JSONValue?) -> ChatError {
        switch error?["type"]?.string {
        case "overloaded_error", "api_error", "timeout_error": .serverBusy
        case "rate_limit_error": .rateLimited(retryAfter: nil)
        default: .other(error?["message"]?.string ?? "알 수 없는 오류")
        }
    }
}
