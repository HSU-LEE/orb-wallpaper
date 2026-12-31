import Foundation

/// 마이크와 음성 합성을 붙이기 전까지 쓰는 가짜 목소리 크기.
public enum DemoVoice {
    public static func level(at time: Double) -> Float {
        let syllables = 0.5 + 0.5 * sin(time * 11)
        let phrase = min(max(0.5 + 0.9 * sin(time * 1.7), 0), 1)
        return Float(syllables * phrase)
    }
}
