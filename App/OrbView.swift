import OrbCore
import RealityKit
import SwiftUI

/// 커튼 한 장에 담긴 화면: 3D 구체와 그 아래의 답변, 입력칸.
struct OrbView: View {
    let model: OrbModel
    let assistant: Assistant
    let status: CurtainWindow.Status
    let openSettings: () -> Void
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
                let seconds = Float(event.deltaTime)
                assistant.fadeLevel(over: seconds)
                if let preview = model.preview {
                    scene.advance(by: seconds, state: preview, level: nil)
                } else {
                    scene.advance(by: seconds, state: assistant.state, level: assistant.level)
                }
            }
        }
        .overlay(alignment: .bottom) {
            AskBar(assistant: assistant, isActive: status.isTyping, openSettings: openSettings)
                .frame(width: status.askArea.width, height: status.askArea.height)
                .padding(.bottom, status.askArea.minY)
        }
        .overlay(alignment: .bottom) {
            // 내려오는 커튼의 끝단.
            Rectangle().fill(assistant.state.color.opacity(0.6)).frame(height: 2)
        }
        .ignoresSafeArea()
    }
}
