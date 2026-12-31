import Foundation
import Testing
@testable import AssistantChat
#if canImport(Security)
import Security
#endif

private func signIn(clientID: String? = nil) -> SignIn {
    SignIn(hostID: "urn:uuid:1", clientID: clientID, port: 50123, state: "state-1", nonce: "nonce-1", verifier: "v", challenge: "c")
}

private func query(_ url: URL) -> [String: String] {
    Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
}

@Test func firstSignInRegistersThisMac() {
    let first = query(signIn().url), later = query(signIn(clientID: "app_1").url)
    #expect(first["client_id"] == "dynamic_agent_client")
    #expect(first["agent_name_hint"] == "Orb")
    #expect(first["redirect_uri"] == "http://127.0.0.1:50123/auth/callback")
    #expect(first["scope"]?.hasSuffix("chatgpt.tokens.use.direct") == true)
    #expect(later["client_id"] == "app_1")
    #expect(later["agent_name_hint"] == nil)
}

@Test func onlyOurOwnCallbackCounts() throws {
    let reply = try signIn().callback("/auth/callback?code=abc&state=state-1&client_id=app_1")
    #expect(reply?.code == "abc" && reply?.clientID == "app_1")
    #expect(try signIn().callback("/auth/callback?code=abc&state=other&client_id=app_1") == nil)
    #expect(try signIn().callback("/favicon.ico") == nil)
    #expect(throws: SignIn.Failure.declined) { try signIn().callback("/auth/callback?error=access_denied&state=state-1") }
    #expect(throws: SignIn.Failure.invalidReply) { try signIn().callback("/auth/callback?state=state-1") }
}

@Test func formValuesAreEscaped() {
    #expect(String(decoding: SignIn.refreshRequest(token: "a+b/c&d=한", clientID: "x"), as: UTF8.self).contains("refresh_token=a%2Bb%2Fc%26d%3D%ED%95%9C&"))
}

@Test func signingInWithoutThePlanIsNotEnough() throws {
    func tokens(_ scope: String) throws -> SignIn.Tokens {
        try SignIn.Tokens(Data(#"{"access_token":"a","refresh_token":"r","expires_in":3600,"scope":"\#(scope)"}"#.utf8), now: Date(timeIntervalSince1970: 0))
    }
    #expect(try tokens("openid chatgpt.tokens.use.direct").expires == Date(timeIntervalSince1970: 3600))
    #expect(throws: SignIn.Failure.planNotShared) { try tokens("openid email") }
}

private let token = "eyJhbGciOiAiUlMyNTYiLCAia2lkIjogImsxIn0.eyJpc3MiOiAiaHR0cHM6Ly9hdXRoLm9wZW5haS5jb20iLCAiYXVkIjogWyJhcHBfMSJdLCAibm9uY2UiOiAibm9uY2UtMSIsICJleHAiOiAyMDAwLCAiZW1haWwiOiAidG9raUBleGFtcGxlLmNvbSJ9.Tk33hJiB4-hwqCSOLhpz7E1yEYF9uaHQI-nIt3SyZODFyKKtwDPJeM2u6pm3M0N164GVYTsfQZC8ioeIriy8Oe6VTq6f3ZfoJdxRqUAPu2LjXPQxq0DjfnVSWo5GEW2blJjREcaBWP3bY0zyNcKC7gT6O_MKZ8meIKZEinyNAipnaTwK0UnJMu0p7x_lXjUXl_9LWUbeFIlELsOOMgwiRC76r2AEAns4hKDTgXancOSKLAknB_VEes_nDl8EGuA0Nybn_OCYdSSFrytvhHB6ab5DVN-FxUIlGSpT0PdJ40M2L0ap53T-W-impwJm1okV_h4DJ22E1iB0sWVd0Fe97g"
private let keys = Data(#"{"keys":[{"kid":"k0","kty":"RSA","n":"AQ","e":"AQAB"},{"kid":"k1","kty":"RSA","n":"0MvUMfuPRLOSyZ59EvomX6fMtoVLA2GQTrYibTRk2KIJTZHE5SGqQkZGGAPXKZzZx5aFTciiY28Z3LFg7Xu1I7Ci1Gk1nZiK28QlQImTartuZQTfE7r7L3joJODwymTnZmobOYV2kavmCtvFntDYxe2iiqnDPr7NGg8iKN-GQxB3L76Nwulr87v2os5LoJV-7At3CAlsxojdf0pjfbJCziE7gHJ556wGp4CLqJVT57g-mU4IbdYC_seiDh26bO5BUns1h9x47qHdyTLjXttuN7rbtsNX75MqC5s5X26nT9S5zDpdTTAHAFQQp4rD6gHHysItZul9eBbKZgZ-Axy8Lw","e":"AQAB"}]}"#.utf8)

@Test func idTokenIsChecked() throws {
    let token = try IDToken(token)
    let now = Date(timeIntervalSince1970: 1000)
    #expect(try signIn().email(in: token, clientID: "app_1", now: now) == "toki@example.com")
    #expect(throws: SignIn.Failure.self) { try signIn().email(in: token, clientID: "app_2", now: now) }
    #expect(throws: SignIn.Failure.self) { try signIn().email(in: token, clientID: "app_1", now: Date(timeIntervalSince1970: 3000)) }
    let key = try token.publicKey(in: keys)
    #expect(key == Data(base64Encoded: "MIIBCgKCAQEA0MvUMfuPRLOSyZ59EvomX6fMtoVLA2GQTrYibTRk2KIJTZHE5SGqQkZGGAPXKZzZx5aFTciiY28Z3LFg7Xu1I7Ci1Gk1nZiK28QlQImTartuZQTfE7r7L3joJODwymTnZmobOYV2kavmCtvFntDYxe2iiqnDPr7NGg8iKN+GQxB3L76Nwulr87v2os5LoJV+7At3CAlsxojdf0pjfbJCziE7gHJ556wGp4CLqJVT57g+mU4IbdYC/seiDh26bO5BUns1h9x47qHdyTLjXttuN7rbtsNX75MqC5s5X26nT9S5zDpdTTAHAFQQp4rD6gHHysItZul9eBbKZgZ+Axy8LwIDAQAB"))
    #if canImport(Security)
    let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
    let secKey = try #require(SecKeyCreateWithData(key as CFData, attributes, nil))
    #expect(SecKeyVerifySignature(secKey, .rsaSignatureMessagePKCS1v15SHA256, token.signedPart as CFData, token.signature as CFData, nil))
    #endif
}

@Test func modelsHiddenByOpenAIAreLeftOut() throws {
    let data = Data(#"{"models":[{"slug":"a","display_name":"A","visibility":"list"},{"slug":"b","visibility":"hide"}]}"#.utf8)
    #expect(try ChatGPTModel.list(from: data) == [ChatGPTModel(id: "a", name: "A")])
}

private func read(_ events: String...) throws -> ChatGPTReader {
    var reader = ChatGPTReader()
    for event in events { _ = try reader.read("data: " + event) }
    return reader
}

@Test func chatGPTAnswers() throws {
    var reader = ChatGPTReader()
    #expect(try reader.read(#"data: {"type":"response.output_text.delta","delta":"안녕"}"#) == .text("안녕"))
    #expect(throws: ChatError.connectionLost) { try reader.outcome() }
    _ = try reader.read(#"data: {"type":"response.output_item.done","item":{"type":"message","id":"m1","content":[{"type":"output_text","text":"안녕"}]}}"#)
    _ = try reader.read(#"data: {"type":"response.completed","response":{}}"#)
    #expect(try reader.outcome() == .finished)
    #expect(reader.history.count == 1)
}

@Test func chatGPTAsksForTools() throws {
    let reader = try read(
        #"{"type":"response.output_item.done","item":{"type":"reasoning","encrypted_content":"zz"}}"#,
        #"{"type":"response.output_item.done","item":{"type":"function_call","id":"fc_1","call_id":"call_1","name":"open_app","arguments":"{\"name\":\"사파리\"}"}}"#,
        #"{"type":"response.completed"}"#
    )
    let call = ToolCall(id: "call_1", name: "open_app", input: ["name": "사파리"])
    #expect(try reader.outcome() == .needs([call]))
    #expect(reader.history.first?["encrypted_content"] == "zz")
    #expect(ChatGPTService(model: "m").answers([(call, ToolResult("열었다"))]) == [["type": "function_call_output", "call_id": "call_1", "output": "열었다"]])
}

@Test func chatGPTFailuresHaveReasons() throws {
    #expect(throws: ChatError.planLimit) {
        try read(#"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded","message":"x"}}}"#)
    }
    #expect(throws: ChatError.cutOff) { try read(#"{"type":"response.incomplete","response":{"incomplete_details":{"reason":"max_output_tokens"}}}"#).outcome() }
    let service = ChatGPTService(model: "m")
    #expect(service.error(status: 403, body: Data(#"{"detail":"지역 제한"}"#.utf8), retryAfter: nil) == .forbidden("지역 제한"))
    #expect(service.error(status: 401, body: Data(), retryAfter: nil) == .signedOut)
}

@Test func planRequestsLeaveOutForbiddenFields() throws {
    let service = ChatGPTService(model: "m")
    let body = try JSONDecoder().decode(JSONValue.self, from: service.body(history: [service.question("?", context: "")]))
    #expect(body["store"] == false && body["stream"] == true)
    #expect(body["max_output_tokens"] == nil)
}
