import Testing
@testable import AssistantChat

private func split(_ pieces: String...) -> [String] {
    var splitter = SentenceSplitter()
    return pieces.flatMap { splitter.add($0) } + [splitter.finish()].compactMap { $0 }
}

@Test func sentencesComeOutAsSoonAsTheyEnd() {
    var splitter = SentenceSplitter()
    #expect(splitter.add("안녕하").isEmpty)
    #expect(splitter.add("세요. 반").first == "안녕하세요.")
    #expect(splitter.add("가워요!").isEmpty)
    #expect(splitter.finish() == "반가워요!")
    #expect(splitter.finish() == nil)
}

@Test func numbersAreNotCut() {
    #expect(split("원주율은 3.", "14예요. 끝") == ["원주율은 3.14예요.", "끝"])
}

@Test func japaneseAndLinesAreCut() {
    #expect(split("空は青い。海も青い。\n\n- 끝") == ["空は青い。", "海も青い。", "- 끝"])
    #expect(split("...\n").isEmpty)
}

@Test func transcriptFollowsCorrections() {
    var transcript = Transcript()
    for heard in ["하늘", "하늘은 외", "하늘은 왜 파래"] { transcript.update(heard) }
    #expect(transcript.text == "하늘은 왜 파래")
    transcript.update("")
    #expect(transcript.text == "하늘은 왜 파래")
}

@Test func transcriptSurvivesAPause() {
    var transcript = Transcript()
    for heard in ["내일 서울 날씨가 어떤지", "그리", "그리고 우산이 필요해"] { transcript.update(heard) }
    #expect(transcript.text == "내일 서울 날씨가 어떤지 그리고 우산이 필요해")
    transcript.update("내일 서울 날씨가 어떤지 그리고 우산이 필요해?")
    #expect(transcript.text == "내일 서울 날씨가 어떤지 그리고 우산이 필요해?")
}

@Test func onlyTheFirstSentenceStopsAtAComma() {
    #expect(split("햇빛이 공기를 지날 때, 파란빛이 흩어지고, 퍼져요.") == ["햇빛이 공기를 지날 때,", "파란빛이 흩어지고, 퍼져요."])
    #expect(split("네, 알겠습니다. 끝") == ["네, 알겠습니다.", "끝"])
}
