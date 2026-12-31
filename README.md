# 오브

Mac 바탕화면에 사는 3D 비서. 지금은 1단계라 구체와 일곱 가지 상태만 있고, 대화는 아직 안 된다.

설계와 단계: [docs/design.md](docs/design.md)

## 실행

macOS 15 이상, Xcode 16 이상이 필요하다.

1. `OrbWallpaper.xcodeproj`를 Xcode로 연다.
2. ⌘R을 누른다. Dock에는 나타나지 않고 바탕화면과 메뉴 막대에만 나타난다.
3. 메뉴 막대의 점 무늬 아이콘에서 상태를 바꾼다. 종료도 여기서 한다.

## 어디를 고치면 되나

| 바꾸고 싶은 것 | 파일 |
|---|---|
| 상태별 색, 크기, 빠르기 | `Packages/OrbCore/Sources/OrbCore/OrbLook.swift` |
| 입자가 움직이는 방식 | `Packages/OrbCore/Sources/OrbCore/ParticleField.swift` |
| 카메라, 배경, 입자 수 | `App/OrbScene.swift` |
| 바탕화면에 깔리는 창 | `App/WallpaperWindow.swift` |

## 테스트

```bash
swift test --package-path Packages/OrbCore
```
