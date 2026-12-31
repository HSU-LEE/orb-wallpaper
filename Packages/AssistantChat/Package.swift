// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AssistantChat",
    platforms: [.macOS(.v15)],
    products: [.library(name: "AssistantChat", targets: ["AssistantChat"])],
    targets: [
        .target(name: "AssistantChat"),
        .testTarget(name: "AssistantChatTests", dependencies: ["AssistantChat"]),
    ]
)
