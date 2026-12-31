import Foundation

/// 읽을 글을 모델이 배운 모양으로 다듬는다.
enum VoiceText {
    static func prepared(_ text: String, language: String) -> String {
        var text = text
        for (mark, plain) in [
            ("“", "\""), ("”", "\""), ("‘", "'"), ("’", "'"), ("—", "-"), ("–", "-"), ("~", "에서 "), ("·", ", "), ("…", "..."),
        ] { text = text.replacingOccurrences(of: mark, with: plain) }
        // 소리로 읽을 수 없는 기호와 이모지는 뺀다. 숫자도 이모지의 재료라서 따로 남긴다.
        let kept = text.decomposedStringWithCompatibilityMapping.unicodeScalars.filter { scalar in
            !"[]|/\\#*_`<>{}^".unicodeScalars.contains(scalar)
                && !(scalar.properties.isEmojiPresentation || (0x1F000...0x1FAFF).contains(scalar.value) || (0xFE00...0xFE0F).contains(scalar.value))
        }
        text = String(String.UnicodeScalarView(kept)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for mark in [",", ".", "!", "?"] { text = text.replacingOccurrences(of: " " + mark, with: mark) }
        // 끝맺는 부호가 없으면 말끝이 어색하게 잘린다.
        if let last = text.last, !".!?,:;\"')".contains(last) { text += "." }
        return "<\(language)>\(text)</\(language)>"
    }
}
