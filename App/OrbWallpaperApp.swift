import OrbCore
import SwiftUI

@main
struct OrbWallpaperApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra("오브", systemImage: "circle.hexagongrid.fill") {
            OrbMenu(model: delegate.model)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = OrbModel()
    private var window: WallpaperWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = WallpaperWindow(content: OrbView(model: model))
        window.fillMainScreen()
        window.orderFront(nil)
        self.window = window

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
    }

    /// 해상도가 바뀌거나 모니터를 꽂고 뺐을 때.
    @objc private func screensChanged() {
        window?.fillMainScreen()
    }
}

private struct OrbMenu: View {
    @Bindable var model: OrbModel

    var body: some View {
        Picker("상태", selection: $model.state) {
            ForEach(OrbState.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.inline)
        Divider()
        Toggle("일시정지", isOn: $model.isPaused)
        Button("오브 종료") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

extension OrbState {
    var title: String {
        switch self {
        case .idle: "대기"
        case .listening: "듣는 중"
        case .thinking: "생각 중"
        case .working: "작업 중"
        case .speaking: "말하는 중"
        case .needsApproval: "허락 필요"
        case .error: "오류"
        }
    }
}
