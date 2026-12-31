import AppKit
import AssistantChat
import EventKit

/// 사용자의 허락이 필요한 일.
struct Approval: Equatable {
    let question: String
    let details: [String]
}

/// AI가 부탁한 일을 이 Mac에서 한다.
///
/// 무엇이 허락을 받아야 하는지는 AI가 아니라 여기서 정한다. 웹페이지나 파일 이름에 숨은 지시에
/// AI가 속더라도 할 수 있는 일은 이 목록을 벗어나지 못한다.
@MainActor
final class DeskTools {
    private let calendar = EKEventStore()

    func run(_ call: ToolCall, approve: (Approval) async -> Bool) async -> ToolResult {
        do {
            switch DeskTool(rawValue: call.name) {
            case .calendarEvents: return try await events(call.input)
            case .addCalendarEvent: return try await addEvent(call.input, approve: approve)
            case .findFiles: return try await findFiles(named: call.input["name"]?.string ?? "")
            case .openApp: return try await openApp(named: call.input["name"]?.string ?? "")
            case nil: return ToolResult("없는 도구: \(call.name)", isError: true)
            }
        } catch let error as BadInput {
            return ToolResult(error.message, isError: true)
        } catch {
            return ToolResult(error.localizedDescription, isError: true)
        }
    }

    // MARK: 일정

    private func events(_ input: JSONValue) async throws -> ToolResult {
        let span = try TimeSpan(input, from: "from", to: "to", longestDays: 62)
        guard try await calendarAllowed() else { return Self.calendarDenied }
        let found = calendar.events(matching: calendar.predicateForEvents(withStart: span.start, end: span.end, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
        guard !found.isEmpty else { return ToolResult("이 기간에는 일정이 없다.") }
        var lines = found.prefix(80).map { event in
            let time = event.isAllDay ? "\(event.startDate.formatted(date: .complete, time: .omitted)) 하루 종일" : Self.text(event.startDate, event.endDate)
            let place = event.location.map { $0.isEmpty ? "" : " | 장소: \($0.prefix(100))" } ?? ""
            return "\(time) | \((event.title ?? "제목 없음").prefix(200))\(place)"
        }
        if found.count > lines.count { lines.append("(\(found.count)개 가운데 \(lines.count)개만 보여 줌)") }
        return ToolResult(lines.joined(separator: "\n"))
    }

    private func addEvent(_ input: JSONValue, approve: (Approval) async -> Bool) async throws -> ToolResult {
        let span = try TimeSpan(input, from: "start", to: "end", longestDays: 31)
        let title = input["title"]?.string ?? "", place = input["location"]?.string ?? ""
        guard !title.isEmpty else { throw BadInput(message: "title이 비어 있다.") }

        var details = [title, Self.text(span.start, span.end)]
        if !place.isEmpty { details.append(place) }
        guard await approve(Approval(question: "이 일정을 추가할까요?", details: details)) else {
            return ToolResult("사용자가 추가하지 않겠다고 했다. 다시 시도하지 말 것.", isError: true)
        }
        guard try await calendarAllowed() else { return Self.calendarDenied }
        let event = EKEvent(eventStore: calendar)
        (event.title, event.startDate, event.endDate) = (title, span.start, span.end)
        if !place.isEmpty { event.location = place }
        event.calendar = calendar.defaultCalendarForNewEvents
        guard event.calendar != nil else { return ToolResult("일정을 넣을 캘린더가 없다.", isError: true) }
        try calendar.save(event, span: .thisEvent)
        return ToolResult("추가했다.")
    }

    private func calendarAllowed() async throws -> Bool {
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess { return true }
        return try await calendar.requestFullAccessToEvents()
    }

    private static let calendarDenied = ToolResult(
        "캘린더 권한이 없다. 시스템 설정 > 개인정보 보호 및 보안 > 캘린더에서 오브를 켜야 한다고 사용자에게 알릴 것.", isError: true
    )

    private static func text(_ start: Date, _ end: Date) -> String {
        let sameDay = Calendar.current.isDate(start, inSameDayAs: end)
        return start.formatted(date: .complete, time: .shortened) + " ~ " + end.formatted(date: sameDay ? .omitted : .complete, time: .shortened)
    }

    // MARK: 파일과 앱

    private func findFiles(named name: String) async throws -> ToolResult {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count >= 2 else { throw BadInput(message: "이름은 두 글자 이상이어야 한다.") }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths = try await Self.spotlight(name, in: home)
            .filter { !$0.hasPrefix(home + "/Library/") && !$0.contains("/.") }
        guard !paths.isEmpty else { return ToolResult("이름에 '\(name)'이 들어간 파일이 없다.") }
        let dated = paths.prefix(200).map { path in
            (path, (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? .distantPast)
        }
        let lines = dated.sorted { $0.1 > $1.1 }.prefix(20).map { path, date in
            "~\(path.dropFirst(home.count)) | \(date.formatted(date: .numeric, time: .shortened))"
        }
        return ToolResult("최근에 고친 순서, 모두 \(paths.count)개\n" + lines.joined(separator: "\n"))
    }

    /// 셸을 거치지 않으므로 이름에 어떤 글자가 있어도 명령으로 읽히지 않는다.
    private nonisolated static func spotlight(_ name: String, in folder: String) async throws -> [String] {
        try await Task.detached {
            let process = Process(), output = Pipe()
            process.executableURL = URL(filePath: "/usr/bin/mdfind")
            process.arguments = ["-onlyin", folder, "-name", name]
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let stopping = DispatchWorkItem { process.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: stopping)
            let data = try output.fileHandleForReading.readToEnd() ?? Data()
            stopping.cancel()
            return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
        }.value
    }

    private func openApp(named name: String) async throws -> ToolResult {
        func plain(_ text: String) -> String {
            text.replacingOccurrences(of: ".app", with: "").replacingOccurrences(of: " ", with: "").lowercased()
        }
        let wanted = plain(name)
        guard !wanted.isEmpty else { throw BadInput(message: "name이 비어 있다.") }
        let files = FileManager.default
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                       "/System/Cryptexes/App/System/Applications", files.homeDirectoryForCurrentUser.path + "/Applications"]
        let apps = folders.flatMap { folder in
            ((try? files.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".app") }.map { "\(folder)/\($0)" }
        }
        // 화면에 보이는 이름(사파리)과 파일 이름(Safari)을 모두 본다.
        let names = apps.map { path in (path, [plain(files.displayName(atPath: path)), plain((path as NSString).lastPathComponent)]) }
        let exact = names.filter { $0.1.contains(wanted) }.map(\.0)
        let similar = names.filter { $0.1.contains { $0.contains(wanted) } }.map(\.0)
        guard let path = exact.first ?? (similar.count == 1 ? similar.first : nil) else {
            let hint = similar.isEmpty ? "" : " 비슷한 앱: " + similar.prefix(8).map(files.displayName(atPath:)).joined(separator: ", ")
            return ToolResult("'\(name)' 앱을 찾지 못했다.\(hint)", isError: true)
        }
        _ = try await NSWorkspace.shared.openApplication(at: URL(filePath: path), configuration: .init())
        return ToolResult("\(files.displayName(atPath: path)) 앱을 열었다.")
    }
}

extension DeskTool {
    /// 하는 동안 화면에 보여 줄 말.
    var activity: String {
        switch self {
        case .calendarEvents: "일정을 보는 중"
        case .addCalendarEvent: "일정을 추가하는 중"
        case .findFiles: "파일을 찾는 중"
        case .openApp: "앱을 여는 중"
        }
    }
}
