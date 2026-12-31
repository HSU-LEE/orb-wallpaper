import OrbCore
import SwiftUI

@main
struct OrbWallpaperApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra("오브", systemImage: "circle.hexagongrid.fill") {
            OrbMenu(model: delegate.model, app: delegate)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = OrbModel()
    let preferences = makePreferences()
    private(set) lazy var assistant = makeAssistant()

    private var wallpaper: WallpaperWindow?
    private var hotKey: HotKey?
    private let focus = AskBarWindow.Focus()
    private lazy var askBar = AskBarWindow(
        focus: focus,
        content: AskBar(assistant: assistant, focus: focus, openSettings: { [weak self] in self?.openSettings() })
    )
    private lazy var settingsWindow: NSWindow = {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(preferences: preferences)))
        window.title = "오브 설정"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.setContentSize(SettingsView.size)
        window.center()
        return window
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let wallpaper = WallpaperWindow(content: OrbView(model: model, assistant: assistant))
        self.wallpaper = wallpaper
        placeWindows()
        wallpaper.orderFrontRegardless()
        askBar.orderFrontRegardless()
        wallpaper.onClick = { [weak self] in self?.askBar.rest() }
        askBar.onLeave = { [weak self] in
            self?.askBar.rest()
            self?.wallpaper?.rest()
        }

        NotificationCenter.default.addObserver(
            self, selector: #selector(placeWindows),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )

        hotKey = HotKey { [weak self] in self?.askOrSetUp() }
        if hotKey == nil { NSLog("단축키 \(HotKey.title)를 다른 앱이 쓰고 있어 등록하지 못했습니다.") }

        #if DEBUG
        if Rehearsal.isOn { return Rehearsal.run(on: self) }
        #endif
        // 처음 켰을 때 키를 넣을 곳과 개인정보 안내를 보여 준다.
        if preferences.key == nil { openSettings() }
    }

    /// 배경화면을 앞으로 불러내 입력받는다. 이미 나와 있으면 돌려보낸다. 아직 키가 없으면 설정부터 연다.
    func askOrSetUp() {
        if preferences.key == nil { return openSettings() }
        if focus.isActive { return askBar.rest() }
        wallpaper?.raise()
        askBar.raise()
    }

    func openSettings() {
        askBar.rest()
        NSApp.activate()
        settingsWindow.makeKeyAndOrderFront(nil)
    }

    /// 해상도가 바뀌거나 모니터를 꽂고 뺐을 때.
    @objc private func placeWindows() {
        // screens의 첫 번째가 메뉴 막대가 있는 주 모니터다. NSScreen.main은 지금 쓰는 창에 따라 바뀐다.
        guard let screen = NSScreen.screens.first else { return }
        wallpaper?.setFrame(screen.frame, display: true)
        askBar.place(on: screen)
    }

    private static func makePreferences() -> Preferences {
        #if DEBUG
        if Rehearsal.isOn { return Rehearsal.preferences() }
        #endif
        return Preferences()
    }

    private func makeAssistant() -> Assistant {
        #if DEBUG
        if let rehearsed = Rehearsal.assistant(preferences) { return rehearsed }
        #endif
        return Assistant(preferences: preferences)
    }
}

private struct OrbMenu: View {
    @Bindable var model: OrbModel
    let app: AppDelegate

    var body: some View {
        Button("물어보기 (\(HotKey.title))", action: app.askOrSetUp)
        Button("설정...", action: app.openSettings)
        Divider()
        Picker("상태 미리 보기", selection: $model.preview) {
            Text("끄기").tag(OrbState?.none)
            ForEach(OrbState.allCases, id: \.self) { Text($0.title).tag(OrbState?.some($0)) }
        }
        Toggle("일시정지", isOn: $model.isPaused)
        Divider()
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
