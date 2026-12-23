// swift-tools-version: 6.2
import PackageDescription

let relaxed: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "TryRealWindow",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "DemoUI", swiftSettings: relaxed),                                               // 试验用的小界面
        .target(name: "WindowShot", swiftSettings: relaxed),                                           // 几种截图办法
        .executableTarget(name: "RealWindow", dependencies: ["DemoUI", "WindowShot"], swiftSettings: relaxed),
        .executableTarget(name: "shot", dependencies: ["WindowShot"], swiftSettings: relaxed),         // 命令行小工具
        .testTarget(name: "WindowShotTests", dependencies: ["DemoUI", "WindowShot"], swiftSettings: relaxed),
    ]
)
