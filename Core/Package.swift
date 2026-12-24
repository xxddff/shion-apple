// swift-tools-version: 6.4
import PackageDescription

// 协议和状态。不碰 AppKit，也没有第三方依赖，所以 Linux 上也能编、能测。
let package = Package(
    name: "ShionCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ShionProtocol", targets: ["ShionProtocol"]),
        .library(name: "ShionKit", targets: ["ShionKit"]),
    ],
    targets: [
        .target(name: "ShionProtocol"),
        .target(name: "ShionKit", dependencies: ["ShionProtocol"]),
        .testTarget(name: "ShionProtocolTests", dependencies: ["ShionProtocol"]),
        .testTarget(name: "ShionKitTests", dependencies: ["ShionKit"], exclude: ["server.mjs", "live.mjs"]),
    ]
)
