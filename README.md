# 오브

Mac 바탕화면에 사는 3D 비서. 지금은 2단계로, 글로 묻고 답을 받을 수 있다. 음성과 도구는 아직 없다.

설계와 단계: [docs/design.md](docs/design.md)

## 실행

macOS 15 이상, Xcode 16 이상이 필요하다.

1. `OrbWallpaper.xcodeproj`를 Xcode로 연다.
2. ⌘R을 누른다. Dock에는 나타나지 않고 메뉴 막대에 아이콘이 생긴다.
3. 처음 켜면 설정 창이 뜬다. [Claude Console](https://platform.claude.com/settings/keys)에서 만든 API 키를 넣는다.
4. 메뉴 막대 바로 아래 가운데의 작은 손잡이를 아래로 끌면 오브가 커튼처럼 내려온다. 바로 입력하면 된다.
5. 빈 곳을 잡고 위로 올리거나 Esc를 누르면 원래 배경화면으로 돌아간다.

다른 창이 바탕화면을 가리고 있을 때는 어디서든 ⌃⌥O를 누른다. 다시 누르면 돌아간다.

종료, 설정, 상태 미리 보기는 메뉴 막대의 점 무늬 아이콘에 있다.

코드를 고쳐 다시 빌드하면 macOS가 키체인 접근을 다시 물을 수 있다. 정식 서명이 없는 앱은 빌드할 때마다
다른 앱으로 보이기 때문이다.

## 어디를 고치면 되나

| 바꾸고 싶은 것 | 파일 |
|---|---|
| 상태별 색, 크기, 빠르기 | `Packages/OrbCore/Sources/OrbCore/OrbLook.swift` |
| 입자가 움직이는 방식 | `Packages/OrbCore/Sources/OrbCore/ParticleField.swift` |
| 카메라, 배경, 입자 수 | `App/OrbScene.swift` |
| 커튼과 손잡이 | `App/CurtainWindow.swift`, `App/CurtainHandle.swift`, `Packages/OrbCore/Sources/OrbCore/Pull.swift` |
| 비서의 말투와 지시문 | `Packages/AssistantChat/Sources/AssistantChat/Conversation.swift` |
| 답변 상태를 구체에 잇는 부분 | `App/Assistant.swift` |
| 입력칸과 답변의 모양 | `App/AskBar.swift` |
| 설정 창 | `App/SettingsView.swift` |
| 단축키 | `App/HotKey.swift` |

## 테스트

```bash
swift test --package-path Packages/OrbCore
swift test --package-path Packages/AssistantChat
```
