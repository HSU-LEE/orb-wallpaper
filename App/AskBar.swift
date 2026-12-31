import OrbCore
import SwiftUI

/// 구체 아래에 놓이는 말과 입력칸.
struct AskBar: View {
    /// 입력칸 아래에 커튼 손잡이가 놓이는 자리의 높이.
    static let gripHeight: CGFloat = 32

    let assistant: Assistant
    let isActive: Bool
    let openSettings: () -> Void

    @State private var text = ""
    @FocusState private var isTyping: Bool

    private var glow: Color { assistant.state.color }

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)
            caption
                .transition(.opacity)
            bar
        }
        .padding(.horizontal, 24)
        .padding(.bottom, Self.gripHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            Capsule().fill(.white.opacity(0.35)).frame(width: 44, height: 4).padding(.bottom, 8)
        }
        .environment(\.colorScheme, .dark)
        .animation(.smooth(duration: 0.35), value: assistant.state)
        .animation(.smooth(duration: 0.25), value: assistant.activity)
        .onChange(of: isActive, initial: true) { isTyping = isActive }
    }

    // MARK: 말

    @ViewBuilder private var caption: some View {
        if assistant.state == .listening {
            line(assistant.heard.isEmpty ? "듣고 있어요" : assistant.heard, opacity: assistant.heard.isEmpty ? 0.6 : 0.95)
                .lineLimit(4)
                .truncationMode(.head)
        } else if let approval = assistant.approval {
            card(approval)
        } else if let problem = assistant.problem {
            line(problem, opacity: 0.95)
        } else if assistant.question.isEmpty, assistant.answer.isEmpty {
            welcome
        } else {
            VStack(spacing: 8) {
                if !assistant.question.isEmpty {
                    Text(assistant.question)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
                if let activity = assistant.activity {
                    line(activity, opacity: 0.7).phaseAnimator([1, 0.5]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 0.9) }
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
        }
    }

    private func line(_ text: String, opacity: Double) -> some View {
        Text(text)
            .font(.title3)
            .lineSpacing(5)
            .foregroundStyle(.white.opacity(opacity))
            .multilineTextAlignment(.center)
            .shadow(color: .black.opacity(0.6), radius: 8)
    }

    private var answer: some View {
        line(assistant.answer.trimmingCharacters(in: .whitespacesAndNewlines), opacity: 0.95)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity)
    }

    /// 아직 아무것도 묻지 않았을 때. 무엇을 부탁할 수 있는지 보여 준다.
    private var welcome: some View {
        VStack(spacing: 14) {
            line(Self.greeting(at: .now), opacity: 0.9)
            HStack(spacing: 8) {
                ForEach(["오늘 일정 알려 줘", "30분 뒤에 알려 줘", "지금 화면 좀 봐 줘"], id: \.self) { example in
                    Button(example) { assistant.ask(example) }
                        .buttonStyle(ChipStyle())
                }
            }
        }
    }

    private static func greeting(at date: Date) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<11: "좋은 아침이에요"
        case 11..<17: "무엇을 도와드릴까요?"
        case 17..<22: "오늘 하루 어땠어요?"
        default: "늦은 시간이네요. 뭐 도와드릴까요?"
        }
    }

    private func card(_ approval: Approval) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(approval.question).font(.headline)
                ForEach(approval.details, id: \.self) { detail in
                    Text(detail).font(.callout).foregroundStyle(.white.opacity(0.75)).lineLimit(3)
                }
            }
            HStack {
                Spacer()
                Button("안 할래요") { assistant.answerApproval(false) }
                    .buttonStyle(ChipStyle())
                Button(approval.accept) { assistant.answerApproval(true) }
                    .buttonStyle(ChipStyle(isMain: true))
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: 520)
        .glassy(in: .rect(cornerRadius: 20, style: .continuous))
    }

    // MARK: 입력칸

    private var bar: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(glow)
                .frame(width: 8, height: 8)
                .shadow(color: glow, radius: 4)
            TextField("", text: $text, prompt: Text("무엇이든 물어보세요").foregroundStyle(.white.opacity(0.5)))
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .foregroundStyle(.white)
                .tint(.white)
                .focused($isTyping)
                .onSubmit(send)
            buttons
        }
        .padding(.leading, 20)
        .padding(.trailing, 10)
        .frame(maxWidth: 520)
        .frame(height: 48)
        .glassy(in: .capsule)
        .shadow(color: glow.opacity(assistant.isBusy ? 0.35 : 0), radius: 16)
    }

    private var buttons: some View {
        HStack(spacing: 2) {
            if assistant.state == .listening {
                icon("다 말했어요", "arrow.up", isMain: true, action: assistant.finishListening)
            } else if !text.isEmpty {
                icon("보내기", "arrow.up", isMain: true, action: send)
            } else if assistant.isBusy {
                icon("멈추기", "stop.fill", isMain: true, action: assistant.stop)
            } else {
                if !assistant.question.isEmpty { icon("새 대화", "square.and.pencil", action: assistant.startOver) }
                icon("말하기 (\(HotKey.title)를 누르고 있어도 됩니다)", "mic", action: assistant.startListening)
            }
            icon("설정", "gearshape", action: openSettings)
        }
    }

    private func icon(_ title: String, _ symbol: String, isMain: Bool = false, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(IconStyle(isMain: isMain))
            .help(title)
    }

    private func send() {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        assistant.ask(text)
        text = ""
    }
}

// MARK: 모양

private extension View {
    /// 뒤의 색이 은은하게 비치는 어두운 유리.
    func glassy(in shape: some InsettableShape) -> some View {
        background(.black.opacity(0.32), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.14)) }
    }
}

private struct ChipStyle: ButtonStyle {
    var isMain = false
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(isMain ? .semibold : .regular))
            .foregroundStyle(isMain ? .black : .white.opacity(0.85))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(isMain ? .white.opacity(isHovered ? 1 : 0.9) : .white.opacity(isHovered ? 0.2 : 0.1), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .contentShape(.capsule)
            .onHover { isHovered = $0 }
            .animation(.smooth(duration: 0.15), value: isHovered)
    }
}

private struct IconStyle: ButtonStyle {
    let isMain: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: isMain ? 12 : 14, weight: isMain ? .bold : .regular))
            .foregroundStyle(isMain ? .black : .white.opacity(isHovered ? 1 : 0.7))
            .frame(width: 28, height: 28)
            .background(isMain ? .white.opacity(0.9) : .white.opacity(isHovered ? 0.15 : 0), in: .circle)
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .contentShape(.circle)
            .onHover { isHovered = $0 }
            .animation(.smooth(duration: 0.15), value: isHovered)
    }
}
