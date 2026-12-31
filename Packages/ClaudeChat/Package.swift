// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClaudeChat",
    platforms: [.macOS(.v15)],
    products: [.library(name: "ClaudeChat", targets: ["ClaudeChat"])],
    targets: [
        .target(name: "ClaudeChat"),
        .testTarget(name: "ClaudeChatTests", dependencies: ["ClaudeChat"]),
    ]
)
