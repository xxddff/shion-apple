// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TryRealWindow",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "DemoUI"),                                                 // 试验用的小界面
        .target(name: "WindowShot"),                                             // 截自己的窗口，测试里用
        .executableTarget(name: "RealWindow", dependencies: ["DemoUI"]),         // 普通应用，不知道有人在截图
        .testTarget(name: "WindowShotTests", dependencies: ["DemoUI", "WindowShot"]),
    ]
)
