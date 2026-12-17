// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShionApple",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(name: "ShionProtocol", targets: ["ShionProtocol"]),
        .library(name: "ShionKit", targets: ["ShionKit"]),
        .library(name: "ShionUI", targets: ["ShionUI"])
    ],
    targets: [
        .target(
            name: "ShionProtocol",
            path: "Sources/ShionProtocol"
        ),
        .target(
            name: "ShionKit",
            dependencies: ["ShionProtocol"],
            path: "Sources/ShionKit",
            resources: [
                .process("Resources")
            ]
        ),
        .target(
            name: "ShionUI",
            dependencies: ["ShionProtocol", "ShionKit"],
            path: "Sources/ShionUI"
        ),
        .testTarget(
            name: "ShionProtocolTests",
            dependencies: ["ShionProtocol", "ShionKit"],
            path: "Tests/ShionProtocolTests"
        ),
        .testTarget(
            name: "ShionUITests",
            dependencies: ["ShionProtocol", "ShionKit", "ShionUI"],
            path: "Tests/ShionUITests"
        )
    ]
)
