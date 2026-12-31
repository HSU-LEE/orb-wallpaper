import Foundation
import Network

/// 브라우저 로그인이 끝나고 돌아올 곳. 이 Mac 안에서만 닿을 수 있고, 로그인하는 동안만 열려 있다.
final class CallbackServer: Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "orb.sign-in")

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    /// 열린 포트 번호.
    func start(onRequest: @escaping @Sendable (_ target: String) async -> (status: String, message: String)) async throws -> UInt16 {
        listener.newConnectionHandler = { [queue] connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                // 첫 줄: GET /auth/callback?code=... HTTP/1.1
                let parts = String(decoding: data ?? Data(), as: UTF8.self).prefix { $0 != "\r\n" && $0 != "\n" }.split(separator: " ")
                guard parts.count == 3, parts[0] == "GET" else { return connection.cancel() }
                let target = String(parts[1])
                Task {
                    let reply = await onRequest(target)
                    connection.send(content: Self.page(reply), completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }
        return try await withCheckedThrowingContinuation { ready in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    ready.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    ready.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }

    private static func page(_ reply: (status: String, message: String)) -> Data {
        let html = """
            <!doctype html><html lang="ko"><meta charset="utf-8"><title>오브</title>
            <body style="background:#05060f;color:#fff;font:20px -apple-system;display:grid;place-items:center;height:90vh">\(reply.message)</body></html>
            """
        return Data("""
            HTTP/1.1 \(reply.status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)
            """.utf8)
    }
}
