import Foundation

/// AI가 앱에 부탁한 일 하나.
public struct ToolCall: Equatable, Sendable {
    public let id: String
    public let name: String
    public let input: JSONValue
}

public struct ToolResult: Equatable, Sendable {
    public let text: String
    public let isError: Bool

    public init(_ text: String, isError: Bool = false) {
        (self.text, self.isError) = (text, isError)
    }
}

/// 앱이 AI에게 빌려주는 도구. 이름과 설명은 서비스에 상관없이 같다.
public enum DeskTool: String, CaseIterable, Sendable {
    case calendarEvents = "calendar_events"
    case addCalendarEvent = "add_calendar_event"
    case findFiles = "find_files"
    case openApp = "open_app"

    var description: String {
        switch self {
        case .calendarEvents:
            "사용자의 Mac 캘린더에서 기간 안의 일정을 읽는다. 일정, 약속, 비는 시간을 물으면 쓴다."
        case .addCalendarEvent:
            "캘린더에 일정을 추가한다. 부르면 앱이 사용자에게 내용을 보여 주고 허락을 받으므로 따로 되묻지 않아도 된다. 날짜나 시각을 알 수 없을 때만 먼저 묻는다."
        case .findFiles:
            "사용자의 홈 폴더에서 이름으로 파일을 찾는다. 이름, 위치, 고친 날짜만 알 수 있고 내용은 볼 수 없다."
        case .openApp:
            "Mac에 설치된 앱을 연다. 사용자가 열어 달라고 했을 때만 쓴다."
        }
    }

    var schema: JSONValue {
        func text(_ description: String) -> JSONValue { ["type": "string", "description": .string(description)] }
        let time = "Mac의 현지 시각. 예: 2026-12-31T15:00"
        let fields: [(String, JSONValue)] = switch self {
        case .calendarEvents:
            [("from", text("시작. \(time)")), ("to", text("끝. 시작에서 62일 안. \(time)"))]
        case .addCalendarEvent:
            [("title", text("제목")), ("start", text("시작. \(time)")), ("end", text("끝. 말하지 않았으면 시작 한 시간 뒤. \(time)")),
             ("location", text("장소. 없으면 빈 글"))]
        case .findFiles: [("name", text("파일 이름의 일부"))]
        case .openApp: [("name", text("앱 이름. 예: 사파리"))]
        }
        return [
            "type": "object",
            "properties": .object(Dictionary(uniqueKeysWithValues: fields)),
            "required": .array(fields.map { .string($0.0) }),
            "additionalProperties": false,
        ]
    }
}

/// 도구에 들어온 값이 잘못됐을 때. 글은 AI가 읽고 고쳐 다시 부른다.
public struct BadInput: Error, Equatable {
    public let message: String

    public init(message: String) { self.message = message }
}

public struct TimeSpan: Equatable, Sendable {
    public let start: Date
    public let end: Date

    /// AI가 준 값은 믿지 않고 확인한다.
    public init(_ input: JSONValue, from startKey: String, to endKey: String, longestDays: Int, timeZone: TimeZone = .current) throws {
        func time(_ key: String) throws -> Date {
            let text = input[key]?.string ?? ""
            for format in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd"] {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = timeZone
                formatter.dateFormat = format
                formatter.isLenient = false
                if let date = formatter.date(from: text) { return date }
            }
            throw BadInput(message: "\(key)는 2026-12-31T15:00 같은 모양이어야 한다. 받은 값: \(text)")
        }
        (start, end) = (try time(startKey), try time(endKey))
        guard start < end else { throw BadInput(message: "\(endKey)는 \(startKey)보다 뒤여야 한다.") }
        guard end.timeIntervalSince(start) <= Double(longestDays) * 86400 + 7200 else {
            throw BadInput(message: "기간은 \(longestDays)일을 넘을 수 없다.")
        }
    }
}
