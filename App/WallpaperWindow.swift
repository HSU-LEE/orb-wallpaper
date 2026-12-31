import AppKit
import SwiftUI

/// 바탕화면 그림과 아이콘 사이에 깔리는 창.
final class WallpaperWindow: NSWindow {
    // 바탕화면 그림보다 한 칸 위. 아이콘은 이보다 훨씬 높은 층에 있어서 가려지지 않는다.
    private static let resting = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)

    /// 앞으로 나와 있을 때 빈 곳을 누르면 불린다.
    var onClick: () -> Void = {}

    init(content: some View) {
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        level = Self.resting
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hasShadow = false
        backgroundColor = .black
        contentView = NSHostingView(rootView: content.ignoresSafeArea())
    }

    /// 다른 앱 창들 앞으로 나온다.
    func raise() {
        guard level == Self.resting else { return }
        level = .floating
        ignoresMouseEvents = false // 보이지 않는 뒤쪽 창이 눌리지 않게 한다
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            animator().alphaValue = 1
        }
    }

    /// 바탕화면으로 돌아간다.
    func rest() {
        level = Self.resting
        ignoresMouseEvents = true
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { onClick() } else { super.sendEvent(event) }
    }

    /// macOS가 창을 메뉴 막대 아래로 밀어 내리지 않게 한다.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
