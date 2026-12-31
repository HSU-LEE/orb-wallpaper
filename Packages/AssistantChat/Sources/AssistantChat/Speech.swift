/// 조각조각 오는 답변에서 다 완성된 문장을 떼어 낸다. 소리 내어 읽을 단위가 된다.
public struct SentenceSplitter: Sendable {
    private var pending = ""
    private var isFirst = true

    public init() {}

    public mutating func add(_ piece: String) -> [String] {
        pending += piece
        var sentences: [String] = []
        // 첫 소리가 빨리 나오도록 첫 문장만은 쉼표에서도 끊는다.
        while let end = Self.sentenceEnd(in: pending) ?? (isFirst ? Self.firstPause(in: pending) : nil) {
            isFirst = false
            sentences.append(String(pending[..<end]))
            pending = String(pending[end...])
        }
        return sentences.compactMap(Self.trimmed)
    }

    /// 답변이 끝난 뒤 남은 말.
    public mutating func finish() -> String? {
        defer { pending = "" }
        return Self.trimmed(pending)
    }

    private static func sentenceEnd(in text: String) -> String.Index? {
        for index in text.indices {
            let next = text.index(after: index)
            switch text[index] {
            case "\n", "。", "！", "？":
                return next
            case ".", "!", "?", "…":
                // 3.14 같은 숫자에서 끊지 않도록 뒤에 빈칸이 온 것을 보고 나서 끊는다.
                if next < text.endIndex, text[next].isWhitespace { return next }
            default:
                break
            }
        }
        return nil
    }

    private static func firstPause(in text: String) -> String.Index? {
        guard let comma = text.firstIndex(where: { ",，、".contains($0) }) else { return nil }
        let next = text.index(after: comma)
        // "네," 처럼 짧은 말만 따로 읽으면 뚝뚝 끊겨 들린다.
        guard text.distance(from: text.startIndex, to: comma) >= 8, next < text.endIndex, !text[next].isNumber else { return nil }
        return next
    }

    private static func trimmed(_ text: String) -> String? {
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.contains(where: { $0.isLetter || $0.isNumber }) ? words : nil
    }
}

/// 음성 인식이 계속 고쳐 보내는 글을 하나로 이어 붙인다.
///
/// 기기 안에서 인식할 때는 말을 잠깐 쉬면 앞서 한 말을 버리고 새로 시작하는 일이 있다.
/// 글이 갑자기 절반 아래로 짧아지면 그런 경우로 보고 앞부분을 챙겨 둔다.
public struct Transcript: Sendable {
    private var kept = ""
    private var current = ""

    public init() {}

    public var text: String {
        [kept, current].filter { !$0.isEmpty }.joined(separator: " ")
    }

    public mutating func update(_ heard: String) {
        // 마지막에 전체를 다시 보내 주는 경우에는 그것이 가장 정확하다.
        if !kept.isEmpty, heard.count >= text.count, heard.hasPrefix(kept.prefix(4)) { kept = "" }
        // 끝나면서 빈 글이 오기도 한다. 들은 말을 지우지 않는다.
        guard !heard.isEmpty else { return }
        if heard.count * 2 < current.count { kept = text }
        current = heard
    }
}
