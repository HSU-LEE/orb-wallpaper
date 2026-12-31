import Foundation

/// 소리의 크기를 구체를 움직이는 0에서 1 사이의 값으로 바꾼다.
public enum Loudness {
    public static func level(of samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        let power = samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)
        // 귀는 소리를 비율로 느끼므로 데시벨로 바꾼다. 조용한 방(-50)이 0, 또렷한 말소리(-15)가 1.
        let decibels = 10 * log10(max(power, 1e-10))
        return min(max((decibels + 50) / 35, 0), 1)
    }
}
