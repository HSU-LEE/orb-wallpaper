import AppKit
import SwiftUI

/// 바탕화면 그림과 아이콘 사이에 깔리는 창.
final class WallpaperWindow: NSWindow {
    init(content: some View) {
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        // 바탕화면 그림보다 한 칸 위. 아이콘은 이보다 훨씬 높은 층에 있어서 가려지지 않는다.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hasShadow = false
        backgroundColor = .black
        contentView = NSHostingView(rootView: content.ignoresSafeArea())
    }

    func fillMainScreen() {
        // screens의 첫 번째가 메뉴 막대가 있는 주 모니터다. NSScreen.main은 지금 쓰는 창에 따라 바뀐다.
        guard let screen = NSScreen.screens.first else { return }
        setFrame(screen.frame, display: true)
    }

    /// macOS가 창을 메뉴 막대 아래로 밀어 내리지 않게 한다.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
