import OrbCore
import RealityKit
import SwiftUI

/// 커튼 한 장에 담긴 화면: 3D 구체와 그 아래의 답변, 입력칸.
struct OrbView: View {
    let model: OrbModel
    let assistant: Assistant
    let status: CurtainWindow.Status
    let openSettings: () -> Void

    var body: some View {
        ZStack {
            Color.black
            // 뗐다가 다시 붙이면 예전 장면은 그려지지 않으므로 열 때마다 새로 만든다.
            if status.isShowing { orb }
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
        .task { _ = try? await OrbScene.parts() }
    }

    private var orb: some View {
        RealityView { content in
            content.camera = .virtual
            let scene: OrbScene
            do {
                scene = try OrbScene(parts: await OrbScene.parts())
            } catch {
                NSLog("오브 장면을 만들지 못했습니다: \(error)")
                return
            }
            content.add(scene.root)
            // 화면을 새로 그리기 직전마다 불린다.
            scene.updates = content.subscribe(to: SceneEvents.Update.self) { event in
                let seconds = Float(event.deltaTime)
                if let preview = model.preview {
                    scene.advance(by: seconds, state: preview, level: nil)
                } else {
                    scene.advance(by: seconds, state: assistant.state, level: assistant.level(after: seconds))
                }
            }
        }
    }
}
