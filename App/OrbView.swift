import OrbCore
import RealityKit
import SwiftUI

struct OrbView: View {
    let model: OrbModel
    let assistant: Assistant
    @State private var scene = OrbScene()

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            do {
                try await scene.build()
            } catch {
                NSLog("오브 장면을 만들지 못했습니다: \(error)")
                return
            }
            content.add(scene.root)
            // 화면을 새로 그리기 직전마다 불린다.
            scene.updates = content.subscribe(to: SceneEvents.Update.self) { event in
                guard !model.isPaused else { return }
                let seconds = Float(event.deltaTime)
                assistant.fadeLevel(over: seconds)
                if let preview = model.preview {
                    scene.advance(by: seconds, state: preview, level: nil)
                } else {
                    scene.advance(by: seconds, state: assistant.state, level: assistant.level)
                }
            }
        }
        .overlay(alignment: .bottom) { caption }
    }

    @ViewBuilder private var caption: some View {
        if assistant.showsCaption, let text = assistant.problem ?? (assistant.answer.isEmpty ? nil : assistant.answer) {
            Text(text)
                .font(.title2)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .truncationMode(.head) // 길어지면 앞을 줄이고 방금 온 말을 보여 준다
                .foregroundStyle(.white.opacity(0.9))
                .frame(maxWidth: 640)
                .padding(.bottom, 120) // Dock 위
        }
    }
}
