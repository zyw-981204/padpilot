// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PadPilot",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.0.0")
    ],
    targets: [
        // 纯逻辑层：不依赖任何系统框架，可完整单测
        .target(name: "PadPilotCore", dependencies: ["Yams"], path: "Sources/PadPilotCore"),
        // 应用层：贴着 GameController / AX / CGEvent / AppKit
        .executableTarget(name: "PadPilot", dependencies: ["PadPilotCore"], path: "Sources/PadPilot"),
        .testTarget(name: "PadPilotCoreTests", dependencies: ["PadPilotCore"], path: "Tests/PadPilotCoreTests"),
    ]
)
