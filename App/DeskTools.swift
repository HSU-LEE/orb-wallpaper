import AppKit
import AssistantChat
import EventKit
import PDFKit

/// 사용자의 허락이 필요한 일.
struct Approval: Equatable {
    let question: String
    let details: [String]
    var accept = "허락"
}

/// AI가 부탁한 일을 이 Mac에서 한다.
///
/// 무엇이 허락을 받아야 하는지는 AI가 아니라 앱이 정한다(`DeskTool.isSensitive`). 웹페이지나 파일에 숨은 지시에
/// AI가 속더라도, 전체 권한을 켜지 않은 한 사용자가 보기 전에는 아무것도 바뀌거나 밖으로 나가지 않는다.
@MainActor
final class DeskTools {
    private let calendar = EKEventStore()
    private let eyes = Eyes()
    private let preferences: Preferences
    private let reminders: Reminders
    private let memory: Memory

    init(preferences: Preferences, reminders: Reminders, memory: Memory) {
        (self.preferences, self.reminders, self.memory) = (preferences, reminders, memory)
    }

    func run(_ call: ToolCall, approve: (Approval) async -> Bool) async -> ToolResult {
        guard let tool = DeskTool(rawValue: call.name) else { return ToolResult("없는 도구: \(call.name)", isError: true) }
        do {
            // 값이 잘못됐으면 사용자에게 묻기 전에 AI에게 돌려보낸다.
            let request = try approval(for: tool, call.input)
            if tool.isSensitive, !preferences.hasFullAccess, await !approve(request) {
                return ToolResult("사용자가 허락하지 않았다. 다시 시도하지 말 것.", isError: true)
            }
            return try await perform(tool, call.input)
        } catch let error as BadInput {
            return ToolResult(error.message, isError: true)
        } catch {
            return ToolResult(error.localizedDescription, isError: true)
        }
    }

    private func approval(for tool: DeskTool, _ input: JSONValue) throws -> Approval {
        func text(_ key: String) -> String { input[key]?.string ?? "" }
        switch tool {
        case .addCalendarEvent:
            let span = try TimeSpan(input, from: "start", to: "end", longestDays: 31)
            guard !text("title").isEmpty else { throw BadInput(message: "title이 비어 있다.") }
            return Approval(
                question: "이 일정을 추가할까요?",
                details: [text("title"), Self.text(span.start, span.end), text("location")].filter { !$0.isEmpty }, accept: "추가"
            )
        case .readFile: return Approval(question: "이 파일을 읽어도 될까요?", details: [Self.short(try file(input))], accept: "읽기")
        case .writeFile:
            return Approval(question: "이 파일에 쓸까요?", details: [Self.short(try file(input)), String(text("content").prefix(160))], accept: "쓰기")
        case .moveToTrash: return Approval(question: "휴지통으로 옮길까요?", details: [Self.short(try file(input))], accept: "옮기기")
        case .openItem: return Approval(question: "이것을 열까요?", details: [text("target")], accept: "열기")
        case .lookAtScreen: return Approval(question: "지금 화면을 봐도 될까요?", details: ["화면 사진을 AI에게 보냅니다"], accept: "보기")
        case .lookThroughCamera: return Approval(question: "카메라로 사진을 찍을까요?", details: ["찍은 사진을 AI에게 보냅니다"], accept: "찍기")
        case .runCommand: return Approval(question: "이 명령을 실행할까요?", details: [text("purpose"), text("command")], accept: "실행")
        default: return Approval(question: "", details: [])
        }
    }

    private func perform(_ tool: DeskTool, _ input: JSONValue) async throws -> ToolResult {
        func text(_ key: String) -> String { input[key]?.string ?? "" }
        switch tool {
        case .calendarEvents: return try await events(input)
        case .addCalendarEvent: return try await addEvent(input)
        case .setReminder:
            let date = try LocalTime.date(input, "time")
            guard date > .now else { throw BadInput(message: "이미 지난 시각이다.") }
            let isShown = await reminders.add(text("text"), at: date)
            return ToolResult(isShown ? "맞춰 두었다." : "맞춰 두었지만 알림 권한이 없어 앱이 켜져 있을 때 말로만 알려 줄 수 있다. 시스템 설정 > 알림에서 오브를 켜면 된다고 알릴 것.")
        case .listReminders:
            let lines = reminders.all.map { "id \($0.id) | \($0.date.formatted(date: .complete, time: .shortened)) | \($0.text)" }
            return ToolResult(lines.isEmpty ? "맞춰 둔 알림이 없다." : lines.joined(separator: "\n"))
        case .cancelReminder:
            guard let gone = reminders.cancel(id: text("id")) else { throw BadInput(message: "그런 id의 알림이 없다.") }
            return ToolResult("취소했다: \(gone.text)")
        case .remember:
            return memory.add(text("fact")) ? ToolResult("기억했다.") : ToolResult("더 기억할 자리가 없다. 필요 없는 것을 먼저 지워야 한다.", isError: true)
        case .forget:
            guard memory.remove(text("fact")) else { throw BadInput(message: "그런 기억이 없다. 기억한 것:\n" + memory.facts.joined(separator: "\n")) }
            return ToolResult("지웠다.")
        case .findFiles: return try await findFiles(named: text("name"))
        case .readFile: return try read(try file(input))
        case .writeFile: return try write(text("content"), to: try file(input))
        case .moveToTrash:
            try FileManager.default.trashItem(at: try file(input), resultingItemURL: nil)
            return ToolResult("휴지통으로 옮겼다.")
        case .openApp: return try await openApp(named: text("name"))
        case .openItem: return try open(text("target"))
        case .lookAtScreen: return ToolResult("지금 화면이다.", image: try await eyes.screen())
        case .lookThroughCamera: return ToolResult("방금 카메라로 찍은 사진이다.", image: try await eyes.camera())
        case .setVolume:
            let percent = min(max(input["percent"]?.int ?? 50, 0), 100)
            var error: NSDictionary?
            NSAppleScript(source: "set volume output volume \(percent)")?.executeAndReturnError(&error)
            return error == nil ? ToolResult("음량을 \(percent)으로 했다.") : ToolResult("음량을 바꾸지 못했다.", isError: true)
        case .runCommand: return try await Command.run(text("command"))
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

    private func addEvent(_ input: JSONValue) async throws -> ToolResult {
        let span = try TimeSpan(input, from: "start", to: "end", longestDays: 31)
        let title = input["title"]?.string ?? "", place = input["location"]?.string ?? ""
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
        try await Command.output(of: "/usr/bin/mdfind", ["-onlyin", folder, "-name", name], seconds: 10).text
            .split(separator: "\n").map(String.init)
    }

    private func file(_ input: JSONValue) throws -> URL {
        let path = (input["path"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { throw BadInput(message: "path가 비어 있다.") }
        let full = (path as NSString).expandingTildeInPath
        return URL(filePath: full.hasPrefix("/") ? full : NSHomeDirectory() + "/" + full).standardizedFileURL
    }

    private static func short(_ file: URL) -> String { (file.path as NSString).abbreviatingWithTildeInPath }

    private func read(_ file: URL) throws -> ToolResult {
        let most = 60_000
        let text: String
        switch file.pathExtension.lowercased() {
        case "pdf":
            guard let document = PDFDocument(url: file) else { return ToolResult("PDF를 열 수 없다.", isError: true) }
            text = document.string ?? ""
        case "docx", "doc", "rtf", "rtfd", "odt":
            text = try NSAttributedString(url: file, options: [:], documentAttributes: nil).string
        default:
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: most * 4) ?? Data()
            guard !data.prefix(4096).contains(0) else { return ToolResult("글로 된 파일이 아니다.", isError: true) }
            text = String(decoding: data, as: UTF8.self)
        }
        guard !text.isEmpty else { return ToolResult("비어 있거나 글을 꺼낼 수 없는 파일이다.") }
        return ToolResult(text.count > most ? text.prefix(most) + "\n(너무 길어 앞부분만 읽음)" : text)
    }

    private func write(_ content: String, to file: URL) throws -> ToolResult {
        let files = FileManager.default
        let isReplacing = files.fileExists(atPath: file.path)
        // 바꾸기 전의 것을 되찾을 수 있게 한다.
        if isReplacing { try files.trashItem(at: file, resultingItemURL: nil) }
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: file, atomically: true, encoding: .utf8)
        return ToolResult(isReplacing ? "바꿔 썼다. 앞의 것은 휴지통에 있다." : "새로 썼다.")
    }

    private func open(_ target: String) throws -> ToolResult {
        let link = URL(string: target).flatMap { ["http", "https", "mailto"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
        let url = try link ?? file(["path": .string(target)])
        guard link != nil || FileManager.default.fileExists(atPath: url.path) else { throw BadInput(message: "그런 파일이 없다.") }
        return NSWorkspace.shared.open(url) ? ToolResult("열었다.") : ToolResult("열지 못했다.", isError: true)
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

/// 다른 프로그램을 실행하고 결과를 받는다.
enum Command {
    static func run(_ command: String) async throws -> ToolResult {
        guard !command.isEmpty else { throw BadInput(message: "command가 비어 있다.") }
        let result = try await output(of: "/bin/zsh", ["-c", command], seconds: 60)
        let most = 20_000
        var text = result.text.count > most ? "(앞부분은 줄임)\n" + result.text.suffix(most) : result.text
        if text.isEmpty { text = "(출력 없음)" }
        if result.isStopped { text += "\n(60초가 지나 멈췄다)" }
        return ToolResult(text + "\n종료 코드 \(result.code)", isError: result.code != 0)
    }

    /// 사용자가 멈추거나 시간이 지나면 프로그램도 끝낸다.
    static func output(of program: String, _ arguments: [String], seconds: Double) async throws -> (text: String, code: Int32, isStopped: Bool) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: program)
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = program.hasSuffix("zsh") ? pipe : FileHandle.nullDevice
        let box = ProcessBox(process)
        return try await withTaskCancellationHandler {
            try await Task.detached {
                try process.run()
                let timer = Task {
                    try await Task.sleep(for: .seconds(seconds))
                    box.stop()
                }
                let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
                process.waitUntilExit()
                timer.cancel()
                return (String(decoding: data, as: UTF8.self), process.terminationStatus, box.isStopped)
            }.value
        } onCancel: { box.stop() }
    }

    private final class ProcessBox: @unchecked Sendable {
        private let process: Process
        private let lock = NSLock()
        private var stopped = false
        init(_ process: Process) { self.process = process }
        var isStopped: Bool { lock.withLock { stopped } }
        func stop() {
            lock.withLock {
                if process.isRunning {
                    stopped = true
                    process.terminate()
                }
            }
        }
    }
}

extension DeskTool {
    /// 하는 동안 화면에 보여 줄 말.
    var activity: String {
        switch self {
        case .calendarEvents: "일정을 보고 있어요"
        case .addCalendarEvent: "일정을 넣고 있어요"
        case .setReminder, .listReminders, .cancelReminder: "알림을 챙기고 있어요"
        case .remember, .forget: "기억을 정리하고 있어요"
        case .findFiles: "파일을 찾고 있어요"
        case .readFile: "파일을 읽고 있어요"
        case .writeFile: "파일을 쓰고 있어요"
        case .moveToTrash: "휴지통으로 옮기고 있어요"
        case .openApp, .openItem: "여는 중이에요"
        case .lookAtScreen: "화면을 보고 있어요"
        case .lookThroughCamera: "카메라로 보고 있어요"
        case .setVolume: "소리를 맞추고 있어요"
        case .runCommand: "작업하고 있어요"
        }
    }
}
