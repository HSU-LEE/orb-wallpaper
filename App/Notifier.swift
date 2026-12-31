import Foundation
import Observation
import UserNotifications

/// macOS 알림. 커튼이 닫혀 있거나 앱이 꺼져 있을 때도 사용자에게 닿는다.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    /// 알림을 눌렀을 때.
    var onOpen: () -> Void = {}
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
    }

    func show(title: String, body: String) {
        Task { await add(id: UUID().uuidString, title: title, body: body, at: nil) }
    }

    /// `date`가 nil이면 바로 띄운다. 띄울 수 없으면 false.
    @discardableResult
    func add(id: String, title: String, body: String, at date: Date?) async -> Bool {
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let content = UNMutableNotificationContent()
        (content.title, content.body, content.sound) = (title, String(body.prefix(400)), .default)
        let trigger = date.map {
            UNCalendarNotificationTrigger(
                dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: $0), repeats: false
            )
        }
        return (try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))) != nil
    }

    func cancel(id: String) { center.removePendingNotificationRequests(withIdentifiers: [id]) }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await onOpen()
    }

    /// 설정 창을 보고 있을 때도 알림을 띄운다.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .sound] }
}

/// 정한 시각에 알려 주는 일. macOS 알림으로 띄우고, 앱이 켜져 있으면 소리 내어 말한다.
@MainActor
final class Reminders {
    struct Reminder: Codable, Equatable {
        let id: String
        let text: String
        let date: Date
    }

    var onDue: (Reminder) -> Void = { _ in }
    private(set) var all: [Reminder] { didSet { defaults.set(try? JSONEncoder().encode(all), forKey: "reminders") } }
    private let defaults: UserDefaults
    private let notifier: Notifier
    private var ticking: Task<Void, Never>?

    init(defaults: UserDefaults, notifier: Notifier) {
        (self.defaults, self.notifier) = (defaults, notifier)
        all = defaults.data(forKey: "reminders").flatMap { try? JSONDecoder().decode([Reminder].self, from: $0) } ?? []
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// 알림을 띄울 권한이 없으면 false. 그래도 앱이 켜져 있으면 말로는 알려 준다.
    func add(_ text: String, at date: Date) async -> Bool {
        let reminder = Reminder(id: String(UUID().uuidString.prefix(8)).lowercased(), text: text, date: date)
        all = (all + [reminder]).sorted { $0.date < $1.date }
        return await notifier.add(id: reminder.id, title: "오브 알림", body: text, at: date)
    }

    func cancel(id: String) -> Reminder? {
        guard let reminder = all.first(where: { $0.id == id }) else { return nil }
        all.removeAll { $0.id == id }
        notifier.cancel(id: id)
        return reminder
    }

    private func tick() {
        let due = all.filter { $0.date <= .now }
        guard !due.isEmpty else { return }
        all.removeAll { $0.date <= .now }
        // 앱이 꺼져 있거나 Mac이 자는 동안 지나간 것은 macOS 알림이 이미 알렸다.
        due.filter { $0.date.timeIntervalSinceNow > -60 }.forEach(onDue)
    }
}

/// 다음 대화에서도 쓰려고 기억해 둔 사실들. 이 Mac에만 저장하고, 물을 때 고른 AI에게 함께 보낸다.
@MainActor @Observable
final class Memory {
    private(set) var facts: [String] { didSet { defaults.set(facts, forKey: "memory") } }
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        facts = defaults.stringArray(forKey: "memory") ?? []
    }

    /// 자리가 없으면 false.
    func add(_ fact: String) -> Bool {
        let fact = String(fact.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        guard !fact.isEmpty, !facts.contains(fact) else { return true }
        guard facts.count < 200 else { return false }
        facts.append(fact)
        return true
    }

    func remove(_ fact: String) -> Bool {
        guard facts.contains(fact) else { return false }
        facts.removeAll { $0 == fact }
        return true
    }
}
