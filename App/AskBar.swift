import OrbCore
import SwiftUI

/// 구체 아래에 놓이는 답변 자막과 입력칸.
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
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            caption
            bar
        }
        .padding(.horizontal, 24)
        .padding(.bottom, Self.gripHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            Capsule().fill(.white.opacity(0.3)).frame(width: 44, height: 4).padding(.bottom, 8)
        }
        .environment(\.colorScheme, .dark)
        .animation(.easeInOut(duration: 0.4), value: assistant.state)
        .animation(.easeOut(duration: 0.25), value: isActive)
        .onChange(of: isActive, initial: true) { isTyping = isActive }
    }

    @ViewBuilder private var caption: some View {
        if assistant.state == .listening {
            Text(assistant.heard.isEmpty ? "듣고 있어요" : assistant.heard)
                .font(.title3)
                .foregroundStyle(assistant.heard.isEmpty ? glow.opacity(0.8) : .white)
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .truncationMode(.head)
        } else if let approval = assistant.approval {
            approvalCard(approval)
        } else if let problem = assistant.problem {
            Text(problem)
                .font(.title3)
                .foregroundStyle(Color(red: 1, green: 0.75, blue: 0.45))
                .multilineTextAlignment(.center)
        } else if let activity = assistant.activity {
            Label(activity, systemImage: "circle.dotted").font(.title3).foregroundStyle(glow)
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

    private func approvalCard(_ approval: Approval) -> some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(approval.question).font(.headline).foregroundStyle(glow)
                ForEach(approval.details, id: \.self) { Text($0).lineLimit(2) }
            }
            .foregroundStyle(.white)
            Spacer(minLength: 0)
            Button("안 할래요") { assistant.answerApproval(false) }
            Button("추가") { assistant.answerApproval(true) }
                .buttonStyle(.borderedProminent)
                .tint(glow)
        }
        .padding(16)
        .frame(maxWidth: 520)
        .background(Color(red: 0.05, green: 0.06, blue: 0.12).opacity(0.9), in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(glow.opacity(0.5)) }
    }

    private var answer: some View {
        Text(assistant.answer.trimmingCharacters(in: .whitespacesAndNewlines))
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
        .shadow(color: glow.opacity(isActive ? 0.45 : 0), radius: 14)
        .opacity(isActive || assistant.isBusy ? 1 : 0.8)
    }

    private var prompt: Text {
        Text("무엇이든 물어보세요")
            .foregroundStyle(.white.opacity(0.55))
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            if assistant.state == .listening {
                Button("다 말했어요", systemImage: "arrow.up.circle.fill", action: assistant.finishListening)
            } else if assistant.isBusy {
                Button("멈추기", systemImage: "stop.fill", action: assistant.stop)
            } else if !text.isEmpty {
                Button("보내기", systemImage: "arrow.up.circle.fill", action: send)
            } else {
                if !assistant.question.isEmpty {
                    Button("새 대화", systemImage: "plus.bubble", action: assistant.startOver)
                }
                Button("말하기", systemImage: "mic.fill", action: assistant.startListening)
            }
            Button("설정", systemImage: "gearshape", action: openSettings)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .font(.system(size: 15))
        .foregroundStyle(.white.opacity(0.7))
    }

    private func send() {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        assistant.ask(text)
        text = ""
    }
}
