import OrbCore
import RealityKit
import SwiftUI

struct OrbView: View {
    let model: OrbModel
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
                scene.advance(by: Float(event.deltaTime), state: model.state)
            }
        }
    }
}
