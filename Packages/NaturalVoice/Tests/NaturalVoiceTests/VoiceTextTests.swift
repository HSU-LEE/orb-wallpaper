import Testing
@testable import NaturalVoice

private func prepared(_ text: String) -> String {
    VoiceText.prepared(text, language: "ko").precomposedStringWithCanonicalMapping
}

@Test func textIsMadeReadable() {
    #expect(prepared("안녕하세요") == "<ko>안녕하세요.</ko>")
    #expect(prepared("**좋아요** 😀 !") == "<ko>좋아요!</ko>")
    #expect(prepared("3시~4시, 우산 챙기세요.") == "<ko>3시에서 4시, 우산 챙기세요.</ko>")
}
