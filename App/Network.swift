import AssistantChat
import Foundation

/// 앱이 쓰는 모든 인터넷 연결.
enum Network {
    static let session: URLSession = {
        // 대화 내용을 디스크 캐시에 남기지 않는다.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60 // 아무 소식 없이 기다리는 시간
        configuration.timeoutIntervalForResource = 600 // 답변 하나에 걸리는 전체 시간
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    /// 답변을 한 줄씩 받는다. 200이 아니면 `describe`가 옮긴 오류를 던진다.
    static func lines(
        _ request: URLRequest, describe: (_ status: Int, _ body: Data, _ retryAfter: Double?) -> ChatError
    ) async throws -> AsyncThrowingStream<String, any Error> {
        let (bytes, response) = try await translatingErrors { try await session.bytes(for: request) }
        guard let http = response as? HTTPURLResponse else { throw ChatError.connectionLost }
        guard http.statusCode == 200 else {
            var body = Data()
            for try await byte in bytes.prefix(64_000) { body.append(byte) }
            throw describe(http.statusCode, body, http.value(forHTTPHeaderField: "retry-after").flatMap(Double.init))
        }

        return AsyncThrowingStream { stream in
            let reading = Task {
                do {
                    try await translatingErrors {
                        for try await line in bytes.lines { stream.yield(line) }
                    }
                    stream.finish()
                } catch {
                    stream.finish(throwing: error)
                }
            }
            stream.onTermination = { _ in reading.cancel() }
        }
    }

    static func data(_ request: URLRequest) async throws -> (body: Data, status: Int) {
        let (data, response) = try await translatingErrors { try await session.data(for: request) }
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    static func post(_ url: String, body: Data, headers: [String: String]) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    private static func translatingErrors<T>(_ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed: throw ChatError.offline
            default: throw ChatError.connectionLost
            }
        }
    }
}

/// 다른 주소로 넘기라는 응답을 따라가지 않는다. 따라가면 키나 토큰도 그 주소로 간다.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}

/// 사용자의 API 키로 Anthropic에 보낸다.
struct ClaudeTransport: ChatTransport {
    let key: String
    let service: ClaudeService

    func lines(for body: Data) async throws -> AsyncThrowingStream<String, any Error> {
        let request = Network.post("https://api.anthropic.com/v1/messages", body: body, headers: [
            "anthropic-version": "2026-10-21",
            "anthropic-beta": "server-side-fallback-2026-07-01",
            "x-api-key": key,
        ])
        return try await Network.lines(request, describe: service.error)
    }
}

/// 로그인한 ChatGPT 계정으로 OpenAI에 보낸다.
struct ChatGPTTransport: ChatTransport {
    let account: ChatGPTAccount
    let service: ChatGPTService

    func lines(for body: Data) async throws -> AsyncThrowingStream<String, any Error> {
        do {
            return try await send(body, token: account.accessToken())
        } catch ChatError.signedOut {
            // 토큰이 예정보다 일찍 무효가 됐을 수 있으니 한 번만 새로 받아 다시 해 본다.
            return try await send(body, token: account.accessToken(renewing: true))
        }
    }

    private func send(_ body: Data, token: String) async throws -> AsyncThrowingStream<String, any Error> {
        let request = Network.post("https://api.openai.com/v1/responses", body: body, headers: ["authorization": "Bearer \(token)"])
        return try await Network.lines(request, describe: service.error)
    }
}
