import Foundation

/// OpenAI의 "Continue with ChatGPT" 로그인 한 번.
///
/// 오픈소스나 사용자의 컴퓨터에서 도는 앱에 열려 있는 방식이다. 앱마다 미리 등록하지 않고,
/// 처음 로그인할 때 이 Mac의 번호로 등록되어 client_id를 받는다.
/// https://developers.openai.com/siwc/token-sharing-open-source
public struct SignIn: Sendable {
    public static let tokenURL = URL(string: "https://auth.openai.com/api/accounts/oauth/token")!
    public static let revokeURL = URL(string: "https://auth.openai.com/api/accounts/oauth/revoke")!
    public static let keysURL = URL(string: "https://auth.openai.com/.well-known/jwks.json")!
    public static let callbackPath = "/auth/callback"
    private static let firstClientID = "dynamic_agent_client"
    private static let resource = "https://api.openai.com/v1"
    private static let planScope = "chatgpt.tokens.use.direct"

    public enum Failure: Error, Equatable {
        case declined, invalidReply, planNotShared
    }

    private let hostID: String
    private let savedClientID: String?
    private let state: String
    private let nonce: String
    private let verifier: String
    private let challenge: String
    private let redirect: String

    /// state, nonce, verifier는 매번 새로 만든 긴 난수, challenge는 verifier의 SHA-256이다.
    public init(hostID: String, clientID: String?, port: UInt16, state: String, nonce: String, verifier: String, challenge: String) {
        (self.hostID, savedClientID, self.state, self.nonce) = (hostID, clientID, state, nonce)
        (self.verifier, self.challenge) = (verifier, challenge)
        redirect = "http://127.0.0.1:\(port)\(Self.callbackPath)"
    }

    /// 브라우저로 열 주소.
    public var url: URL {
        var fields = [
            ("client_id", savedClientID ?? Self.firstClientID),
            ("ext_agent_host_id", hostID),
            ("response_type", "code"),
            ("redirect_uri", redirect),
            ("scope", "openid profile email offline_access resource.invoke \(Self.planScope)"),
            ("resource", Self.resource),
            ("state", state),
            ("nonce", nonce),
            ("code_challenge_method", "S256"),
            ("code_challenge", challenge),
        ]
        if savedClientID == nil { fields.append(("agent_name_hint", "Orb")) }
        return URL(string: "https://auth.openai.com/api/accounts/authorize?" + Self.form(fields))!
    }

    /// 브라우저가 돌아온 주소를 읽는다. 다른 곳에서 보낸 요청이면 nil.
    public func callback(_ target: String) throws -> (code: String, clientID: String)? {
        guard let parts = URLComponents(string: target), parts.path == Self.callbackPath else { return nil }
        func value(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
        // 우리가 시작한 로그인인지 확인한다.
        guard value("state") == state else { return nil }
        if let error = value("error") { throw error == "access_denied" ? Failure.declined : .invalidReply }
        guard let code = value("code"), let clientID = value("client_id") ?? savedClientID else { throw Failure.invalidReply }
        return (code, clientID)
    }

    public func tokenRequest(code: String, clientID: String) -> Data {
        Data(Self.form([
            ("grant_type", "authorization_code"), ("client_id", clientID), ("code", code),
            ("code_verifier", verifier), ("redirect_uri", redirect), ("resource", Self.resource),
        ]).utf8)
    }

    public static func refreshRequest(token: String, clientID: String) -> Data {
        Data(form([
            ("grant_type", "refresh_token"), ("client_id", clientID), ("refresh_token", token), ("resource", resource),
        ]).utf8)
    }

    public static func revokeRequest(token: String, clientID: String) -> Data {
        Data(form([("token", token), ("token_type_hint", "refresh_token"), ("client_id", clientID)]).utf8)
    }

    /// 로그인했다는 증표가 우리에게 온 진짜인지 확인하고 이메일을 꺼낸다. 서명은 따로 확인해야 한다.
    public func email(in token: IDToken, clientID: String, now: Date) throws -> String {
        let claims = token.claims
        let audience = claims["aud"]?.array ?? [claims["aud"] ?? .null]
        guard claims["iss"] == "https://auth.openai.com", audience.contains(.string(clientID)),
              claims["nonce"] == .string(nonce), let expiry = claims["exp"]?.int, Double(expiry) > now.timeIntervalSince1970
        else { throw Failure.invalidReply }
        return claims["email"]?.string ?? "ChatGPT 계정"
    }

    static func form(_ fields: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        // alphanumerics에는 한글 같은 글자도 들어 있어 ASCII로 좁힌다.
        allowed.formIntersection(CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(127)))
        return fields.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: allowed)!)" }.joined(separator: "&")
    }

    /// 토큰 서버의 답.
    public struct Tokens: Equatable, Sendable {
        public let access: String
        public let refresh: String?
        public let id: String?
        public let expires: Date

        public init(_ data: Data, now: Date) throws {
            let json = try JSONDecoder().decode(JSONValue.self, from: data)
            guard let access = json["access_token"]?.string else { throw Failure.invalidReply }
            // 로그인은 했지만 요금제를 함께 쓰는 것은 허락하지 않았을 수 있다.
            if let scope = json["scope"]?.string, !scope.split(separator: " ").contains(Substring(planScope)) { throw Failure.planNotShared }
            (self.access, refresh, id) = (access, json["refresh_token"]?.string, json["id_token"]?.string)
            expires = now.addingTimeInterval(Double(json["expires_in"]?.int ?? 3600))
        }
    }
}

/// 서명된 신분 증표(JWT).
public struct IDToken: Sendable {
    public let keyID: String
    public let signedPart: Data
    public let signature: Data
    let claims: JSONValue

    public init(_ text: String) throws {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let header = Data(base64URL: parts[0]), let body = Data(base64URL: parts[1]),
              let signature = Data(base64URL: parts[2])
        else { throw SignIn.Failure.invalidReply }
        let head = try JSONDecoder().decode(JSONValue.self, from: header)
        guard head["alg"] == "RS256", let keyID = head["kid"]?.string else { throw SignIn.Failure.invalidReply }
        (self.keyID, self.signature) = (keyID, signature)
        signedPart = Data("\(parts[0]).\(parts[1])".utf8)
        claims = try JSONDecoder().decode(JSONValue.self, from: body)
    }

    /// 공개 키 목록에서 이 증표의 키를 찾아 macOS가 읽는 모양(PKCS#1 DER)으로 바꾼다.
    public func publicKey(in keys: Data) throws -> Data {
        let list = try JSONDecoder().decode(JSONValue.self, from: keys)["keys"]?.array ?? []
        guard let key = list.first(where: { $0["kid"]?.string == keyID && $0["kty"] == "RSA" }),
              let modulus = key["n"]?.string.flatMap(Data.init(base64URL:)), let exponent = key["e"]?.string.flatMap(Data.init(base64URL:))
        else { throw SignIn.Failure.invalidReply }
        func field(_ tag: UInt8, _ body: Data) -> Data {
            var length = Data()
            if body.count < 128 { length.append(UInt8(body.count)) } else {
                var bytes = Data(), rest = body.count
                while rest > 0 { bytes.insert(UInt8(rest & 255), at: 0); rest >>= 8 }
                length.append(0x80 | UInt8(bytes.count))
                length.append(bytes)
            }
            return Data([tag]) + length + body
        }
        // 첫 비트가 1이면 음수로 읽히므로 앞에 0을 붙인다.
        func number(_ bytes: Data) -> Data { field(0x02, (bytes.first ?? 0) >= 0x80 ? Data([0]) + bytes : bytes) }
        return field(0x30, number(modulus) + number(exponent))
    }
}

extension Data {
    public init?(base64URL text: String) {
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }

    public var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// 이 계정으로 고를 수 있는 모델.
public struct ChatGPTModel: Equatable, Hashable, Sendable {
    public let id: String
    public let name: String

    public static func list(from data: Data) throws -> [ChatGPTModel] {
        let json = try JSONDecoder().decode(JSONValue.self, from: data)
        return (json["models"]?.array ?? json["data"]?.array ?? [])
            .filter { $0["visibility"] == "list" }
            .compactMap { model in
                guard let id = model["slug"]?.string ?? model["id"]?.string else { return nil }
                return ChatGPTModel(id: id, name: model["display_name"]?.string ?? id)
            }
    }
}
