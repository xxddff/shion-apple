// swift-tools-version: 6.4
import PackageDescription

// 试验用的两个程序，不进 App。
let package = Package(
    name: "TryDictate",
    platforms: [.macOS(.v26)],
    dependencies: [.package(name: "ShionApple", path: "../.."), .package(name: "ShionCore", path: "../../Core")],
    targets: [
        .executableTarget(name: "probe", path: "probe"),
        .executableTarget(name: "Hear", dependencies: [.product(name: "ShionMacSystem", package: "ShionApple"), .product(name: "ShionKit", package: "ShionCore")], path: "Hear")
    ]
)
