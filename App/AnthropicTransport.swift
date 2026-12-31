import AssistantChat
import Foundation

/// 사용자의 API 키로 Anthropic에 바로 보낸다.
struct AnthropicTransport: ChatTransport {
    let key: String

    private static let session: URLSession = {
        // 대화 내용을 디스크 캐시에 남기지 않는다.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60 // 아무 소식 없이 기다리는 시간
        configuration.timeoutIntervalForResource = 600 // 답변 하나에 걸리는 전체 시간
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    func lines(for body: Data) async throws -> AsyncThrowingStream<String, any Error> {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.setValue(key, forHTTPHeaderField: "x-api-key")

        let (bytes, response) = try await Self.translatingErrors { try await Self.session.bytes(for: request) }
        guard let http = response as? HTTPURLResponse else { throw ChatError.connectionLost }
        guard http.statusCode == 200 else {
            var body = Data()
            for try await byte in bytes.prefix(64_000) { body.append(byte) }
            let retryAfter = http.value(forHTTPHeaderField: "retry-after").flatMap(Double.init)
            throw ChatError.http(status: http.statusCode, body: body, retryAfter: retryAfter)
        }

        return AsyncThrowingStream { stream in
            let reading = Task {
                do {
                    try await Self.translatingErrors {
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

/// 다른 주소로 넘기라는 응답을 따라가지 않는다. 따라가면 API 키도 그 주소로 간다.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
