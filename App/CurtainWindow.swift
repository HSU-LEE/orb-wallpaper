import AppKit
import Observation
import OrbCore
import SwiftUI

/// 화면 위에서 커튼처럼 내려오는 오브 화면.
///
/// 창은 늘 화면 전체 크기이고, 그 안에서 보이는 부분만 위에서부터 늘어난다. 창 자체를 화면 밖에서
/// 밀어 내리면 위쪽에 놓인 다른 모니터에 창이 비치기 때문이다. 다 올라가면 창을 치워서
/// 원래 배경화면과 아이콘을 그대로 쓸 수 있고, 3D도 그리지 않는다.
final class CurtainWindow: NSPanel {
    /// 화면을 그리는 쪽에서 알아야 하는 것.
    @MainActor @Observable
    final class Status {
        fileprivate(set) var isTyping = false
        /// 커튼이 조금이라도 내려와 있는지. 창을 치워도 3D는 계속 그려지므로 이때만 화면에 붙여 둔다.
        fileprivate(set) var isShowing = false
        /// 답변과 입력칸이 놓이는 자리. 왼쪽 아래가 원점이다.
        fileprivate(set) var askArea = CGRect.zero
    }

    // 바탕화면 아이콘보다 한 칸 위, 보통 앱 창보다는 아래.
    private static let desktop = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

    let status: Status
    /// 다 열렸거나 다 닫혔을 때.
    var onSettle: (_ isOpen: Bool) -> Void = { _ in }
    /// 사용자가 일부러 돌려보냈을 때. 다른 앱으로 넘어간 것과는 다르다.
    var onDismiss: () -> Void = {}

    private let clip = NSView()
    private let scene: NSView
    private var shown: CGFloat = 0
    /// 사용자의 눈에 보이는지.
    var isShown: Bool { isOpen }
    private var isOpen = false
    /// 단축키로 앱 창들 앞에 나와 있는지.
    private var isSummoned = false
    private var wasOpenBeforeSummon = false
    private var pull: Pull?
    private var animation: CADisplayLink?

    init(status: Status, content: some View) {
        self.status = status
        scene = NSHostingView(rootView: content)
        // nonactivatingPanel: 쓰던 앱을 뒤로 보내지 않고 키 입력만 받는다.
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = Self.desktop
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false

        clip.wantsLayer = true
        clip.layer?.backgroundColor = .black
        clip.layer?.cornerCurve = .continuous
        clip.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner] // 아래쪽 두 모서리
        clip.clipsToBounds = true
        clip.addSubview(scene)
        contentView = NSView()
        contentView?.addSubview(clip)
    }

    func place(on screen: NSScreen) {
        setFrame(screen.frame, display: true)
        let bottom = screen.visibleFrame.minY - screen.frame.minY + 8 // Dock 위
        let width = min(680, frame.width - 40)
        let height = max(frame.height * OrbScene.bottomShare - bottom, 150)
        status.askArea = CGRect(x: (frame.width - width) / 2, y: bottom, width: width, height: height)
        show(isOpen ? frame.height : 0)
    }

    // MARK: 열고 닫기

    func open() { settle(open: true) }

    /// 다른 앱 창들 앞으로 나와 입력을 받는다. 이미 입력받는 중이면 돌아간다.
    func toggleSummon() {
        if isKeyWindow && isOpen { dismiss() } else { summon() }
    }

    func summon() {
        if !isSummoned { wasOpenBeforeSummon = isOpen }
        isSummoned = true
        level = .floating
        settle(open: true)
    }

    private func dismiss() {
        onDismiss()
        leave()
    }

    /// 단축키로 나왔으면 나오기 전으로, 마우스로 열었으면 닫는다.
    private func leave() {
        let staysOpen = isSummoned && wasOpenBeforeSummon
        isSummoned = false
        level = Self.desktop
        if !staysOpen { settle(open: false) }
    }

    func beginPull() {
        animation?.invalidate()
        pull = Pull(shown: shown, height: frame.height, y: NSEvent.mouseLocation.y, time: ProcessInfo.processInfo.systemUptime)
        status.isShowing = true
        orderFrontRegardless()
    }

    func continuePull() {
        pull?.move(to: NSEvent.mouseLocation.y, time: ProcessInfo.processInfo.systemUptime)
        if let pull { show(pull.shown) }
    }

    func endPull() {
        guard let pull else { return }
        self.pull = nil
        let opens = pull.endsOpen(at: ProcessInfo.processInfo.systemUptime)
        if isOpen && !opens { onDismiss() }
        settle(open: opens)
    }

    private func settle(open: Bool) {
        isOpen = open
        if open {
            status.isShowing = true
            makeKeyAndOrderFront(nil)
        } else { 
            isSummoned = false
            level = Self.desktop
        }
        animation?.invalidate()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return finish() }
        animation = contentView?.displayLink(target: self, selector: #selector(animate))
        animation?.add(to: .main, forMode: .common)
    }

    /// 남은 거리의 일정 비율씩 다가간다. 처음에 빠르고 끝에서 부드럽게 멈춘다.
    @objc private func animate(_ link: CADisplayLink) {
        let target = isOpen ? frame.height : 0
        let step = 1 - exp(-(link.targetTimestamp - link.timestamp) * 12)
        show(shown + (target - shown) * step)
        if abs(target - shown) < 1 { finish() }
    }

    private func finish() {
        animation?.invalidate()
        animation = nil
        show(isOpen ? frame.height : 0)
        if !isOpen {
            orderOut(nil)
            status.isShowing = false
        }
        onSettle(isOpen)
    }

    private func show(_ length: CGFloat) {
        shown = length
        // 내려오는 동안에는 아래쪽이 둥근 판처럼 보이다가, 다 내려오면 화면에 꼭 맞는다.
        clip.layer?.cornerRadius = min(28, frame.height - length)
        // 장면의 아래 끝을 커튼의 아래 끝에 맞춰 함께 내려오게 한다.
        clip.frame = NSRect(x: 0, y: frame.height - length, width: frame.width, height: length)
        scene.frame = NSRect(origin: .zero, size: frame.size)
    }

    // MARK: 입력

    override var canBecomeKey: Bool { isOpen }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func becomeKey() {
        super.becomeKey()
        status.isTyping = true
    }

    override func resignKey() {
        super.resignKey()
        status.isTyping = false
        if isSummoned { leave() }
    }

    /// Esc
    override func cancelOperation(_ sender: Any?) { dismiss() }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            // 답변을 드래그해 고르거나 입력칸을 누를 때는 커튼이 움직이면 안 된다.
            // 입력칸 아래의 손잡이 자리는 끌 수 있게 남겨 둔다.
            let busy = status.askArea.divided(atDistance: AskBar.gripHeight, from: .minYEdge).remainder
            if busy.contains(event.locationInWindow) { super.sendEvent(event) } else { beginPull() }
        case .leftMouseDragged where pull != nil:
            continuePull()
        case .leftMouseUp where pull != nil:
            endPull()
        default:
            super.sendEvent(event)
        }
    }
}
