import AVFoundation
import OrbCore
import os

/// 소리 스레드가 재고 화면 스레드가 읽는 소리 크기.
final class LevelMeter: Sendable {
    private let stored = OSAllocatedUnfairLock(initialState: Float(0))

    var level: Float { stored.withLock { $0 } }

    func reset() { stored.withLock { $0 = 0 } }

    func measure(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.floatChannelData?[0] else { return }
        let level = Loudness.level(of: UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)))
        stored.withLock { $0 = level }
    }
}
