import AppKit
import Observation
import SwiftUI

/// 배경화면에 놓인 입력칸.
///
/// 눈에는 배경화면의 일부로 보이지만 창은 따로다. 바탕화면에서는 Finder의 아이콘 층이 배경화면 창 위를
/// 전부 덮고 클릭을 가져가므로, 클릭을 받으려면 아이콘보다 한 칸 위에 있어야 한다.
/// 보통 앱 창보다는 아래라서 일하는 데 방해되지 않는다. 투명한 부분의 클릭은 아이콘으로 그대로 지나간다.
final class AskBarWindow: NSPanel {
    @MainActor @Observable
    final class Focus {
        fileprivate(set) var isActive = false
    }

    private static let width: CGFloat = 680
    private static let resting = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

    private let focus: Focus
    /// 사용자가 누르거나 단축키로 불렀을 때만 키 입력을 받는다. 앱이 켜지자마자 키보드를 가로채지 않게 한다.
    private var isInvited = false
    /// 입력을 마치거나 다른 창으로 넘어갔을 때.
    var onLeave: () -> Void = {}

    init(focus: Focus, content: some View) {
        self.focus = focus
        // nonactivatingPanel: 쓰던 앱을 뒤로 보내지 않고 키 입력만 받는다.
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = Self.resting
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        contentView = NSHostingView(rootView: content)
    }

    /// 구체 아래, Dock 위의 빈자리를 차지한다.
    func place(on screen: NSScreen) {
        let bottom = screen.visibleFrame.minY + 24
        let orbBottom = screen.frame.minY + screen.frame.height * OrbScene.bottomShare
        let width = min(Self.width, screen.frame.width - 40)
        setFrame(
            NSRect(x: screen.frame.midX - width / 2, y: bottom, width: width, height: max(orbBottom - bottom, 150)),
            display: true
        )
    }

    func raise() {
        level = .floating + 1
        isInvited = true
        makeKeyAndOrderFront(nil)
    }

    func rest() {
        level = Self.resting
        isInvited = false
        // 키 입력을 놓아 원래 쓰던 창으로 돌려준다.
        if isKeyWindow {
            orderOut(nil)
            orderFrontRegardless()
        }
    }

    override var canBecomeKey: Bool { isInvited }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown && !isKeyWindow {
            isInvited = true
            makeKey()
        }
        super.sendEvent(event)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func becomeKey() {
        super.becomeKey()
        focus.isActive = true
    }

    override func resignKey() {
        super.resignKey()
        focus.isActive = false
        onLeave()
    }

    /// Esc
    override func cancelOperation(_ sender: Any?) { rest() }
}

private func + (level: NSWindow.Level, step: Int) -> NSWindow.Level {
    NSWindow.Level(rawValue: level.rawValue + step)
}
