// swift-tools-version: 6.4
import PackageDescription

// 试验用的，不进 App：录课的同时把声音转成字，撑不撑得住三小时。
let package = Package(
    name: "TryClass",
    platforms: [.macOS(.v26)],
    dependencies: [.package(name: "ShionApple", path: "../.."), .package(name: "ShionCore", path: "../../Core")],
    targets: [.executableTarget(name: "tool", dependencies: [.product(name: "ShionMacSystem", package: "ShionApple"), .product(name: "ShionKit", package: "ShionCore")], path: "tool")]
)
