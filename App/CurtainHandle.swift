import AppKit
import OrbCore
import SwiftUI

/// 메뉴 막대 바로 아래에 늘 떠 있는 작은 손잡이. 아래로 끌거나 누르면 커튼이 내려온다.
///
/// 바탕화면 아무 데서나 끄는 동작은 Finder가 아이콘 여러 개를 고를 때 쓰므로 이 자리에서만 받는다.
final class CurtainHandle: NSPanel {
    private static let size = NSSize(width: 260, height: 26)

    init(assistant: Assistant, curtain: CurtainWindow) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isOpaque = false
        // 완전히 투명한 곳은 클릭이 그냥 지나가므로 눈에 띄지 않을 만큼만 칠한다.
        backgroundColor = .black.withAlphaComponent(0.01)
        hasShadow = false
        hidesOnDeactivate = false
        contentView = GripView(curtain: curtain, pill: NSHostingView(rootView: HandlePill(assistant: assistant)))
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    func place(on screen: NSScreen) {
        let size = Self.size
        let top = screen.visibleFrame.maxY // 메뉴 막대 아래
        setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height), display: true)
    }
}

private final class GripView: NSView {
    private let curtain: CurtainWindow
    private var wasDragged = false

    init(curtain: CurtainWindow, pill: NSView) {
        self.curtain = curtain
        super.init(frame: .zero)
        pill.autoresizingMask = [.width, .height]
        addSubview(pill)
        toolTip = "아래로 끌면 오브가 나옵니다"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("오브 열기")
    }

    required init?(coder: NSCoder) { fatalError("코드로만 만든다") }

    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func accessibilityPerformPress() -> Bool {
        curtain.open()
        return true
    }

    override func mouseDown(with event: NSEvent) {
        wasDragged = false
        curtain.beginPull()
    }

    override func mouseDragged(with event: NSEvent) {
        wasDragged = true
        curtain.continuePull()
    }

    override func mouseUp(with event: NSEvent) {
        if wasDragged { curtain.endPull() } else { curtain.open() }
    }
}

/// 커튼이 올라가 있어도 비서가 지금 무엇을 하는지 색으로 보여 준다.
private struct HandlePill: View {
    let assistant: Assistant

    var body: some View {
        let isQuiet = assistant.state == .idle
        Capsule()
            .fill(isQuiet ? .white.opacity(0.75) : assistant.state.color)
            .frame(width: isQuiet ? 44 : 72, height: 5)
            .shadow(color: isQuiet ? .black.opacity(0.5) : assistant.state.color, radius: isQuiet ? 2 : 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.4), value: assistant.state)
    }
}

extension OrbState {
    var color: Color {
        let rgb = OrbLook.look(for: self).color
        return Color(red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z))
    }
}
