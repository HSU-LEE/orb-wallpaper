// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NaturalVoice",
    platforms: [.macOS(.v15)],
    products: [.library(name: "NaturalVoice", targets: ["NaturalVoice"])],
    targets: [
        // Microsoft가 배포하는 ONNX Runtime (MIT). checksum이 다르면 빌드가 멈춘다.
        .binaryTarget(
            name: "onnxruntime",
            url: "https://download.onnxruntime.ai/pod-archive-onnxruntime-c-1.24.2.zip",
            checksum: "f7100a992d2a8135168c8afd831e6a58b465349101982aa58b3e11d36e600b54"
        ),
        .target(
            name: "CModel", dependencies: ["onnxruntime"],
            linkerSettings: [.linkedLibrary("c++"), .linkedFramework("CoreML"), .linkedFramework("Foundation")]
        ),
        .target(name: "NaturalVoice", dependencies: ["CModel"]),
        .testTarget(name: "NaturalVoiceTests", dependencies: ["NaturalVoice"]),
    ]
)
