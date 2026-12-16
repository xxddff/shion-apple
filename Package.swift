// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShionApple",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(name: "ShionProtocol", targets: ["ShionProtocol"]),
        .library(name: "ShionKit", targets: ["ShionKit"])
    ],
    targets: [
        .target(
            name: "ShionProtocol",
            path: "Sources/ShionProtocol"
        ),
        .target(
            name: "ShionKit",
            dependencies: ["ShionProtocol"],
            path: "Sources/ShionKit"
        ),
        .testTarget(
            name: "ShionProtocolTests",
            dependencies: ["ShionProtocol", "ShionKit"],
            path: "Tests/ShionProtocolTests"
        )
    ]
)
