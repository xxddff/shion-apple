// swift-tools-version: 6.4
import PackageDescription

// 真机试验用的两个小程序，不进正式的 App。
let package = Package(
    name: "RecordTry",
    platforms: [.macOS(.v26)],
    dependencies: [.package(name: "ShionApple", path: "../..")],
    targets: [
        .target(name: "Sound", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "RecordTry", dependencies: ["Sound", .product(name: "ShionMacSystem", package: "ShionApple")], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Player", dependencies: ["Sound"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
