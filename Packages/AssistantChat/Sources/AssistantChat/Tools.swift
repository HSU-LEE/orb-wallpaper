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
    /// AI에게 보여 줄 사진(JPEG).
    public let image: Data?

    public init(_ text: String, isError: Bool = false, image: Data? = nil) {
        (self.text, self.isError, self.image) = (text, isError, image)
    }
}

/// 앱이 AI에게 빌려주는 도구. 이름과 설명은 서비스에 상관없이 같다.
public enum DeskTool: String, CaseIterable, Sendable {
    case calendarEvents = "calendar_events"
    case addCalendarEvent = "add_calendar_event"
    case setReminder = "set_reminder"
    case listReminders = "list_reminders"
    case cancelReminder = "cancel_reminder"
    case remember
    case forget
    case findFiles = "find_files"
    case readFile = "read_file"
    case writeFile = "write_file"
    case moveToTrash = "move_to_trash"
    case openApp = "open_app"
    case openItem = "open_item"
    case lookAtScreen = "look_at_screen"
    case lookThroughCamera = "look_through_camera"
    case setVolume = "set_volume"
    case runCommand = "run_command"

    /// 되돌리기 어렵거나 내용을 밖으로 내보낼 수 있는 일. 전체 권한을 켜지 않았으면 매번 허락을 받는다.
    public var isSensitive: Bool {
        switch self {
        case .addCalendarEvent, .readFile, .writeFile, .moveToTrash, .openItem, .lookAtScreen, .lookThroughCamera, .runCommand: true
        case .calendarEvents, .setReminder, .listReminders, .cancelReminder, .remember, .forget, .findFiles, .openApp, .setVolume: false
        }
    }

    var description: String {
        switch self {
        case .calendarEvents:
            "사용자의 Mac 캘린더에서 기간 안의 일정을 읽는다. 일정, 약속, 비는 시간을 물으면 쓴다."
        case .addCalendarEvent:
            "캘린더에 일정을 추가한다. 날짜나 시각을 알 수 없을 때만 먼저 묻는다."
        case .setReminder:
            "정한 시각에 알림을 띄우고 소리 내어 알려 준다. '30분 뒤에 알려 줘', '7시에 깨워 줘' 같은 부탁에 쓴다."
        case .listReminders: "아직 울리지 않은 알림을 모두 보여 준다."
        case .cancelReminder: "알림을 취소한다. id는 list_reminders로 알아낸다."
        case .remember:
            "다음 대화에서도 쓸 사실 하나를 기억한다. 이름, 취향, 가족, 습관처럼 오래갈 것이 나오거나 기억해 달라고 하면 쓴다. 비밀번호, 카드 번호, 주민등록번호는 기억하지 않는다."
        case .forget: "기억한 사실을 지운다. fact에는 기억한 문장을 그대로 넣는다."
        case .findFiles: "사용자의 홈 폴더에서 이름으로 파일을 찾는다. 이름, 위치, 고친 날짜를 알려 준다."
        case .readFile: "파일의 글을 읽는다. 글, PDF, 워드 문서를 읽을 수 있다."
        case .writeFile: "파일에 글을 쓴다. 이미 있으면 바꾸고, 앞의 것은 휴지통으로 옮긴다."
        case .moveToTrash: "파일이나 폴더를 휴지통으로 옮긴다."
        case .openApp: "Mac에 설치된 앱을 연다."
        case .openItem: "파일, 폴더, 웹 주소를 연다. mailto: 주소를 열면 메일 쓰는 창이 뜬다."
        case .lookAtScreen: "지금 Mac 화면을 찍어 본다. 화면에 보이는 것을 물으면 쓴다."
        case .lookThroughCamera: "Mac의 카메라로 사진을 한 장 찍어 본다. 사용자나 들고 있는 물건을 봐 달라고 하면 쓴다."
        case .setVolume: "스피커의 음량을 바꾼다."
        case .runCommand:
            "zsh 명령을 홈 폴더에서 실행하고 결과를 돌려준다. 다른 도구로 할 수 없을 때만 쓴다. 앱을 조종하려면 osascript를 쓴다. 음악 재생, 다크 모드, 배터리(pmset), 와이파이(networksetup), 잠자기 같은 Mac의 다른 기능도 이것으로 다룬다. 60초를 넘기거나 입력을 기다리는 명령은 쓸 수 없다."
        }
    }

    var schema: JSONValue {
        func text(_ description: String) -> JSONValue { ["type": "string", "description": .string(description)] }
        let time = "Mac의 현지 시각. 예: 2026-12-31T15:00"
        let path = text("경로. 예: ~/Documents/메모.txt")
        let fields: [(String, JSONValue)] = switch self {
        case .calendarEvents:
            [("from", text("시작. \(time)")), ("to", text("끝. 시작에서 62일 안. \(time)"))]
        case .addCalendarEvent:
            [("title", text("제목")), ("start", text("시작. \(time)")), ("end", text("끝. 말하지 않았으면 시작 한 시간 뒤. \(time)")),
             ("location", text("장소. 없으면 빈 글"))]
        case .setReminder: [("text", text("알려 줄 말")), ("time", text("울릴 시각. \(time)"))]
        case .listReminders, .lookAtScreen, .lookThroughCamera: []
        case .setVolume: [("percent", ["type": "integer", "description": "0에서 100. 0은 소리 끄기"])]
        case .cancelReminder: [("id", text("알림의 id"))]
        case .remember, .forget: [("fact", text("한 문장. 예: 사용자의 이름은 민수다."))]
        case .findFiles: [("name", text("파일 이름의 일부"))]
        case .readFile, .moveToTrash: [("path", path)]
        case .writeFile: [("path", path), ("content", text("파일에 쓸 글 전체"))]
        case .openApp: [("name", text("앱 이름. 예: 사파리"))]
        case .openItem: [("target", text("경로나 주소. 예: ~/Downloads, https://apple.com"))]
        case .runCommand: [("command", text("실행할 명령")), ("purpose", text("이 명령으로 하려는 일을 사용자가 알아들을 한 문장으로"))]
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

/// AI가 글로 준 시각. 믿지 않고 확인한다.
public enum LocalTime {
    public static func date(_ input: JSONValue, _ key: String, timeZone: TimeZone = .current) throws -> Date {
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
}

public struct TimeSpan: Equatable, Sendable {
    public let start: Date
    public let end: Date

    public init(_ input: JSONValue, from startKey: String, to endKey: String, longestDays: Int, timeZone: TimeZone = .current) throws {
        start = try LocalTime.date(input, startKey, timeZone: timeZone)
        end = try LocalTime.date(input, endKey, timeZone: timeZone)
        guard start < end else { throw BadInput(message: "\(endKey)는 \(startKey)보다 뒤여야 한다.") }
        guard end.timeIntervalSince(start) <= Double(longestDays) * 86400 + 7200 else {
            throw BadInput(message: "기간은 \(longestDays)일을 넘을 수 없다.")
        }
    }
}
