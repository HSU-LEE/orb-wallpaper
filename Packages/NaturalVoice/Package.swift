// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NaturalVoice",
    platforms: [.macOS(.v15)],
    products: [.library(name: "NaturalVoice", targets: ["NaturalVoice"])],
    targets: [
        // scripts/get-onnxruntime.sh가 받아 둔다.
        .binaryTarget(name: "onnxruntime", path: "onnxruntime.xcframework"),
        .target(name: "CModel", dependencies: ["onnxruntime"]),
        .target(name: "NaturalVoice", dependencies: ["CModel"]),
        .testTarget(name: "NaturalVoiceTests", dependencies: ["NaturalVoice"]),
    ]
)
