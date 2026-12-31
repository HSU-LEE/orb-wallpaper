# 오브

Mac 배경화면 위에서 커튼처럼 내려오는 3D 비서. 말이나 글로 묻고, 답을 듣는다.

설계와 결정한 이유: [docs/design.md](docs/design.md)

## 쓰는 법

macOS 15 이상이 필요하다.

- **열기:** 메뉴 막대 바로 아래 가운데의 작은 손잡이를 아래로 끈다. 어디서든 ⌃⌥O를 짧게 눌러도 된다.
- **말로 묻기:** ⌃⌥O를 누른 채로 말하고 놓는다.
- **글로 묻기:** 열린 화면에서 바로 입력하고 Return을 누른다.
- **닫기:** 빈 곳을 잡고 위로 올리거나 Esc를 누른다.

답하는 AI는 설정에서 고른다.

| AI | 방법 | 비용 |
|---|---|---|
| ChatGPT | 구독 계정으로 로그인 | 요금제의 사용량에서 차감 |
| Claude | [Claude Console](https://platform.claude.com/settings/keys)의 API 키 | 쓴 만큼, 앱에서 월 한도를 정함 |

할 수 있는 일: 일정 보기, 일정 추가(매번 허락), 이름으로 파일 찾기, 앱 열기, 웹 검색.

### 처음 열 때

Apple에 등록된 서명이 없어 macOS가 처음에 막는다. 시스템 설정 > 개인정보 보호 및 보안에서 "그래도 열기"를 누른다.

## 코드에서 실행

Xcode 16 이상으로 `OrbWallpaper.xcodeproj`를 열고 ⌘R을 누른다. 다시 빌드하면 macOS가 키체인 접근이나 마이크 권한을
또 물을 수 있다. 정식 서명이 없는 앱은 빌드할 때마다 다른 앱으로 보이기 때문이다.

설치 파일은 GitHub Actions의 `installer`에 있다.

## 어디를 고치면 되나

| 바꾸고 싶은 것 | 파일 |
|---|---|
| 상태별 색, 크기, 빠르기 | `Packages/OrbCore/Sources/OrbCore/OrbLook.swift` |
| 입자가 움직이는 방식 | `Packages/OrbCore/Sources/OrbCore/ParticleField.swift` |
| 카메라, 배경, 입자 수 | `App/OrbScene.swift` |
| 커튼과 손잡이 | `App/CurtainWindow.swift`, `App/CurtainHandle.swift`, `Packages/OrbCore/Sources/OrbCore/Pull.swift` |
| 입력칸과 답변의 모양 | `App/AskBar.swift` |
| 비서의 말투와 지시문 | `Packages/AssistantChat/Sources/AssistantChat/Service.swift` |
| 도구 | `Packages/AssistantChat/Sources/AssistantChat/Tools.swift`, `App/DeskTools.swift` |
| 듣기, 읽기 | `App/Listener.swift`, `App/Speaker.swift` |
| ChatGPT 로그인 | `Packages/AssistantChat/Sources/AssistantChat/SignIn.swift`, `App/ChatGPTAccount.swift` |
| 상태를 구체에 잇는 부분 | `App/Assistant.swift` |

## 테스트

```bash
swift test --package-path Packages/OrbCore
swift test --package-path Packages/AssistantChat
```
