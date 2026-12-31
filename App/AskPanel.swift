import AppKit
import SwiftUI

/// 단축키로 뜨는 입력창. 쓰던 앱을 뒤로 보내지 않고 키 입력만 받는다.
final class AskPanel: NSPanel {
    init(content: some View) {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        let hosting = NSHostingController(rootView: content)
        hosting.sizingOptions = .preferredContentSize
        contentViewController = hosting
    }

    override var canBecomeKey: Bool { true }

    /// Esc
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }

    func toggle() {
        if isVisible && isKeyWindow { return orderOut(nil) }
        if !isVisible, let screen = NSScreen.main {
            // 구체와 자막을 가리지 않도록 위쪽에 띄운다. 답이 길어지면 아래로 늘어난다.
            let area = screen.visibleFrame
            setFrameTopLeftPoint(NSPoint(x: area.midX - AskView.width / 2, y: area.maxY - area.height * 0.04))
        }
        makeKeyAndOrderFront(nil)
    }
}

struct AskView: View {
    static let width: CGFloat = 560

    let assistant: Assistant
    let openSettings: () -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("무엇이든 물어보세요", text: $text)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isFocused)
                    .onSubmit(send)
                if assistant.isBusy {
                    ProgressView().controlSize(.small)
                    Button("멈추기", systemImage: "stop.fill", action: assistant.stop)
                } else if !assistant.question.isEmpty {
                    Button("새 대화", systemImage: "square.and.pencil", action: assistant.startOver)
                }
                Button("설정", systemImage: "gearshape", action: openSettings)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)

            if !assistant.question.isEmpty {
                Divider()
                Text(assistant.question).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                if !assistant.answer.isEmpty {
                    ScrollView {
                        Text(assistant.answer)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 220)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if let problem = assistant.problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
        }
        .padding(16)
        .frame(width: Self.width)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if note.object is AskPanel { isFocused = true }
        }
    }

    private func send() {
        // 답변 중이면 쓰던 글을 지우지 않는다.
        guard !assistant.isBusy else { return }
        assistant.ask(text)
        text = ""
    }
}
