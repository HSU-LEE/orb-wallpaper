import AppKit
import AssistantChat
import CryptoKit
import Foundation
import Observation

/// ChatGPT 계정 로그인과 토큰. 토큰은 키체인에만 저장한다.
@MainActor @Observable
final class ChatGPTAccount {
    private struct Saved: Codable {
        /// 이 Mac의 번호와, 그것으로 등록해 받은 client_id. 로그아웃해도 남겨 다음 로그인에 쓴다.
        var hostID = "urn:uuid:" + UUID().uuidString.lowercased()
        var clientID: String?
        var session: Session?

        struct Session: Codable {
            var email: String
            var access: String
            var refresh: String?
            var expires: Date
        }
    }

    private(set) var email: String?
    private(set) var isSigningIn = false
    private(set) var problem: String?
    private(set) var models: [ChatGPTModel] = []

    @ObservationIgnored private var saved: Saved
    @ObservationIgnored private let keyStore: KeyStore
    @ObservationIgnored private let openURL: (URL) -> Void
    @ObservationIgnored private var signingIn: Task<Void, Never>?
    @ObservationIgnored private var renewing: Task<String, any Error>?

    init(keyStore: KeyStore = KeyStore(account: "chatgpt"), openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        self.keyStore = keyStore
        self.openURL = openURL
        saved = keyStore.load().flatMap { try? JSONDecoder().decode(Saved.self, from: Data($0.utf8)) } ?? Saved()
        email = saved.session?.email
    }

    // MARK: 로그인

    func signIn() {
        guard !isSigningIn else { return }
        isSigningIn = true
        problem = nil
        signingIn = Task {
            do {
                try await runSignIn()
                await loadModels()
            } catch {
                problem = Self.explain(error)
            }
            isSigningIn = false
        }
    }

    func cancelSignIn() { signingIn?.cancel() }

    private func runSignIn() async throws {
        // 등록을 시작하기 전에 이 Mac의 번호부터 저장해 둔다.
        try save()
        let server = try CallbackServer()
        defer { server.stop() }
        let (replies, reply) = AsyncStream.makeStream(of: Result<(code: String, clientID: String), any Error>.self)

        let verifier = Self.random()
        let (state, nonce) = (Self.random(), Self.random())
        let hostID = saved.hostID, clientID = saved.clientID
        @Sendable func attempt(port: UInt16) -> SignIn {
            SignIn(
                hostID: hostID, clientID: clientID, port: port, state: state, nonce: nonce, verifier: verifier,
                challenge: Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
            )
        }
        let port = try await server.start { target in
            do {
                guard let answer = try attempt(port: 0).callback(target) else { return ("404 Not Found", "없는 주소입니다.") }
                reply.yield(.success(answer))
                return ("200 OK", "로그인했습니다. 이 창을 닫고 오브로 돌아가세요.")
            } catch {
                reply.yield(.failure(error))
                return ("200 OK", "로그인하지 않았습니다. 이 창을 닫아도 됩니다.")
            }
        }
        let signIn = attempt(port: port)
        openURL(signIn.url)

        // 브라우저 창을 그냥 닫아 버리면 알 길이 없으므로 5분만 기다린다.
        let timer = Task {
            try await Task.sleep(for: .seconds(300))
            reply.yield(.failure(SignInProblem.timedOut))
        }
        defer { timer.cancel() }
        guard let first = await replies.first(where: { _ in true }) else { throw CancellationError() }
        let answer = try first.get()

        let tokens = try await tokens(signIn.tokenRequest(code: answer.code, clientID: answer.clientID))
        guard let idText = tokens.id else { throw SignIn.Failure.invalidReply }
        let idToken = try IDToken(idText)
        try await verify(idToken)
        let email = try signIn.email(in: idToken, clientID: answer.clientID, now: .now)

        saved.clientID = answer.clientID
        saved.session = .init(email: email, access: tokens.access, refresh: tokens.refresh, expires: tokens.expires)
        try save()
        self.email = email
    }

    func signOut() {
        if let session = saved.session, let clientID = saved.clientID {
            let request = Self.form(SignIn.revokeURL, SignIn.revokeRequest(token: session.refresh ?? session.access, clientID: clientID))
            Task { _ = try? await Network.data(request) }
        }
        forget()
        problem = nil
    }

    private func forget() {
        saved.session = nil
        email = nil
        models = []
        try? save()
    }

    // MARK: 토큰

    /// 아직 쓸 수 있는 토큰. 곧 끝나면 새로 받는다.
    func accessToken(renewing force: Bool = false) async throws -> String {
        // 갱신용 토큰은 한 번만 쓸 수 있으므로 동시에 두 번 갱신하지 않는다.
        if let renewing { return try await renewing.value }
        guard let session = saved.session, let clientID = saved.clientID else { throw ChatError.signedOut }
        if !force, session.expires.timeIntervalSinceNow > 120 { return session.access }
        guard let refresh = session.refresh else { throw ChatError.signedOut }

        let task = Task {
            let new: SignIn.Tokens
            do {
                new = try await tokens(SignIn.refreshRequest(token: refresh, clientID: clientID))
            } catch SignInProblem.rejected {
                forget()
                throw ChatError.signedOut
            }
            // 기다리는 동안 로그아웃했으면 되살리지 않는다.
            guard saved.session != nil else { throw ChatError.signedOut }
            saved.session?.access = new.access
            saved.session?.refresh = new.refresh ?? refresh
            saved.session?.expires = new.expires
            try save()
            return new.access
        }
        renewing = task
        defer { renewing = nil }
        return try await task.value
    }

    func loadModels() async {
        guard models.isEmpty, let token = try? await accessToken() else { return }
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        guard let reply = try? await Network.data(request), reply.status == 200 else { return }
        models = (try? ChatGPTModel.list(from: reply.body)) ?? []
    }

    private func tokens(_ body: Data) async throws -> SignIn.Tokens {
        let reply = try await Network.data(Self.form(SignIn.tokenURL, body))
        if reply.status >= 500 { throw ChatError.serverBusy }
        guard reply.status == 200 else { throw SignInProblem.rejected }
        return try SignIn.Tokens(reply.body, now: .now)
    }

    private func verify(_ token: IDToken) async throws {
        let keys = try await Network.data(URLRequest(url: SignIn.keysURL)).body
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        guard let key = SecKeyCreateWithData(try token.publicKey(in: keys) as CFData, attributes, nil),
              SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, token.signedPart as CFData, token.signature as CFData, nil)
        else { throw SignIn.Failure.invalidReply }
    }

    private func save() throws {
        let text = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
        if let problem = keyStore.save(text) { throw SignInProblem.keychain(problem) }
    }

    private static func form(_ url: URL, _ body: Data) -> URLRequest {
        Network.post(url.absoluteString, body: body, headers: ["content-type": "application/x-www-form-urlencoded"])
    }

    private static func random() -> String {
        var bytes = Data(count: 32)
        let status = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        precondition(status == errSecSuccess)
        return bytes.base64URL
    }

    private enum SignInProblem: Error {
        case timedOut, rejected, keychain(String)
    }

    private static func explain(_ error: any Error) -> String? {
        switch error {
        case is CancellationError: nil
        case SignIn.Failure.declined: "로그인을 취소했습니다."
        case SignIn.Failure.planNotShared: "ChatGPT 요금제를 쓰도록 허락해야 합니다. 다시 로그인해 주세요."
        case SignInProblem.timedOut: "로그인을 기다리다가 멈췄습니다. 다시 눌러 주세요."
        case SignInProblem.keychain(let reason): "키체인에 저장하지 못했습니다. \(reason)"
        case let error as ChatError: error.message
        default: "로그인하지 못했습니다. 잠시 뒤에 다시 해 주세요."
        }
    }
}
