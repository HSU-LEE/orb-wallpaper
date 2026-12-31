/// 마우스로 커튼을 끄는 동작 하나. 세로 위치는 macOS처럼 위로 갈수록 커진다.
public struct Pull: Sendable {
    private let height: Double
    private let startShown: Double
    private let startY: Double
    private var y: Double
    private var time: Double
    /// 초당 내려온 거리. 위로 올리면 음수.
    private var speed = 0.0

    /// - shown: 끌기 시작할 때 커튼이 내려와 있던 길이
    /// - height: 다 내려왔을 때의 길이
    public init(shown: Double, height: Double, y: Double, time: Double) {
        (self.height, startShown, startY) = (height, shown, y)
        (self.y, self.time) = (y, time)
    }

    /// 커튼이 내려와 있어야 할 길이.
    public var shown: Double { min(max(startShown + startY - y, 0), height) }

    public mutating func move(to newY: Double, time newTime: Double) {
        if newTime > time {
            // 마우스 신호는 들쭉날쭉하므로 앞선 값과 섞어 고르게 한다.
            speed = speed * 0.4 + (y - newY) / (newTime - time) * 0.6
            time = newTime
        }
        y = newY
    }

    /// 손을 놓았을 때 열려야 하는지. 휙 던졌으면 던진 방향으로, 아니면 충분히 끌었는지로 정한다.
    public func endsOpen(at releaseTime: Double) -> Bool {
        if releaseTime - time < 0.1, abs(speed) > 500 { return speed > 0 }
        let wasOpen = startShown > height / 2
        return shown > height * (wasOpen ? 0.75 : 0.25)
    }
}
