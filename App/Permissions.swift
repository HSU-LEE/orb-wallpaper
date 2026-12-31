import AppKit
import AVFoundation
import EventKit
import Observation
import Speech
import UserNotifications

/// macOS가 지키는 권한들. 앱이 대신 켤 수는 없고, 사용자에게 묻거나 설정 화면을 열어 줄 수만 있다.
@MainActor @Observable
final class Permissions {
    enum Kind: String, CaseIterable, Identifiable {
        case microphone, speech, camera, screen, calendar, notifications, files, control
        var id: Self { self }

        var title: String {
            switch self {
            case .microphone: "마이크"
            case .speech: "음성 인식"
            case .camera: "카메라"
            case .screen: "화면 보기"
            case .calendar: "캘린더"
            case .notifications: "알림"
            case .files: "모든 파일"
            case .control: "다른 앱 조종"
            }
        }

        var symbol: String {
            switch self {
            case .microphone: "mic"
            case .speech: "waveform"
            case .camera: "camera"
            case .screen: "rectangle.dashed.badge.record"
            case .calendar: "calendar"
            case .notifications: "bell"
            case .files: "folder"
            case .control: "cursorarrow.motionlines"
            }
        }

        fileprivate var pane: String {
            switch self {
            case .microphone: "com.apple.preference.security?Privacy_Microphone"
            case .speech: "com.apple.preference.security?Privacy_SpeechRecognition"
            case .camera: "com.apple.preference.security?Privacy_Camera"
            case .screen: "com.apple.preference.security?Privacy_ScreenCapture"
            case .calendar: "com.apple.preference.security?Privacy_Calendars"
            case .notifications: "com.apple.Notifications-Settings.extension"
            case .files: "com.apple.preference.security?Privacy_AllFiles"
            case .control: "com.apple.preference.security?Privacy_Accessibility"
            }
        }
    }

    private(set) var granted: Set<Kind> = []
    private(set) var isAsking = false

    func refresh() async {
        var now: Set<Kind> = []
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { now.insert(.microphone) }
        if SFSpeechRecognizer.authorizationStatus() == .authorized { now.insert(.speech) }
        if AVCaptureDevice.authorizationStatus(for: .video) == .authorized { now.insert(.camera) }
        if CGPreflightScreenCaptureAccess() { now.insert(.screen) }
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess { now.insert(.calendar) }
        if await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized { now.insert(.notifications) }
        // 이 권한은 물어볼 방법이 없어서, 권한이 있어야만 읽을 수 있는 파일을 열어 본다.
        let guarded = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
        if let file = FileHandle(forReadingAtPath: guarded) {
            try? file.close()
            now.insert(.files)
        }
        if AXIsProcessTrusted() { now.insert(.control) }
        granted = now
    }

    /// 아직 없는 권한을 차례로 묻는다.
    func askForAll() {
        guard !isAsking else { return }
        isAsking = true
        Task {
            await refresh()
            for kind in Kind.allCases where !granted.contains(kind) { await ask(kind) }
            await refresh()
            isAsking = false
        }
    }

    private func ask(_ kind: Kind) async {
        switch kind {
        case .microphone: _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .speech: await Self.askSpeech()
        case .camera: _ = await AVCaptureDevice.requestAccess(for: .video)
        case .screen: _ = CGRequestScreenCaptureAccess()
        case .calendar: _ = try? await EKEventStore().requestFullAccessToEvents()
        case .notifications: _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        case .files: break // 묻는 창이 없다. 목록의 단추로 설정 화면을 연다.
        case .control: _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
    }

    /// 답이 다른 스레드에서 오므로 메인 액터에 묶이지 않게 따로 만든다.
    private nonisolated static func askSpeech() async {
        await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { _ in done.resume() } }
    }

    func openSettings(for kind: Kind) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:\(kind.pane)")!)
    }
}
