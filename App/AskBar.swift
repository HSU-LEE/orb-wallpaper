import OrbCore
import SwiftUI

/// 구체 아래에 놓이는 답변 자막과 입력칸.
struct AskBar: View {
    let assistant: Assistant
    let focus: AskBarWindow.Focus
    let openSettings: () -> Void

    @State private var text = ""
    @FocusState private var isTyping: Bool

    private var glow: Color {
        let color = OrbLook.look(for: assistant.state).color
        return Color(red: Double(color.x), green: Double(color.y), blue: Double(color.z))
    }

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            if assistant.showsCaption || focus.isActive { caption }
            bar
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 32) // 입력칸의 빛이 잘리지 않을 만큼
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .animation(.easeInOut(duration: 0.4), value: assistant.state)
        .animation(.easeOut(duration: 0.25), value: focus.isActive)
        .onChange(of: focus.isActive) { _, isActive in isTyping = isActive }
    }

    @ViewBuilder private var caption: some View {
        if let problem = assistant.problem {
            Text(problem)
                .font(.title3)
                .foregroundStyle(Color(red: 1, green: 0.75, blue: 0.45))
                .multilineTextAlignment(.center)
        } else if !assistant.answer.isEmpty {
            // 짧으면 그대로, 길면 스크롤. 답이 오는 동안에는 방금 온 말이 보이게 아래에 붙인다.
            ViewThatFits(in: .vertical) {
                answer
                ScrollView { answer }
                    .defaultScrollAnchor(.bottom)
                    .scrollIndicators(.never)
            }
        }
    }

    private var answer: some View {
        Text(assistant.answer)
            .font(.title3)
            .lineSpacing(5)
            .foregroundStyle(.white.opacity(0.92))
            .multilineTextAlignment(.center)
            .shadow(color: .black, radius: 6)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity)
    }

    private var bar: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(glow)
                .frame(width: 8, height: 8)
                .shadow(color: glow, radius: 5)
            TextField("", text: $text, prompt: prompt)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .foregroundStyle(.white)
                .tint(glow)
                .focused($isTyping)
                .onSubmit(send)
            buttons
        }
        .padding(.leading, 20)
        .padding(.trailing, 14)
        .frame(maxWidth: 520)
        .frame(height: 48)
        .background(Color(red: 0.05, green: 0.06, blue: 0.12).opacity(0.85), in: .capsule)
        .overlay {
            Capsule().strokeBorder(
                LinearGradient(colors: [glow.opacity(0.9), glow.opacity(0.15), glow.opacity(0.6)], startPoint: .leading, endPoint: .trailing)
            )
        }
        .shadow(color: glow.opacity(focus.isActive ? 0.45 : 0), radius: 14)
        .opacity(focus.isActive || assistant.isBusy ? 1 : 0.8)
    }

    private var prompt: Text {
        Text(focus.isActive ? "무엇이든 물어보세요" : "눌러서 물어보기  \(HotKey.title)")
            .foregroundStyle(.white.opacity(0.55))
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            if assistant.isBusy {
                Button("멈추기", systemImage: "stop.fill", action: assistant.stop)
            } else if !text.isEmpty {
                Button("보내기", systemImage: "arrow.up.circle.fill", action: send)
            } else if focus.isActive && !assistant.question.isEmpty {
                Button("새 대화", systemImage: "plus.bubble", action: assistant.startOver)
            }
            Button("설정", systemImage: "gearshape", action: openSettings)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .font(.system(size: 15))
        .foregroundStyle(.white.opacity(0.7))
    }

    private func send() {
        // 답변 중이면 쓰던 글을 지우지 않는다.
        guard !assistant.isBusy else { return }
        assistant.ask(text)
        text = ""
    }
}
