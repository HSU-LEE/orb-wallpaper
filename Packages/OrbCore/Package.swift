// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OrbCore",
    platforms: [.macOS(.v15)],
    products: [.library(name: "OrbCore", targets: ["OrbCore"])],
    targets: [
        .target(name: "OrbCore"),
        .testTarget(name: "OrbCoreTests", dependencies: ["OrbCore"]),
    ]
)
