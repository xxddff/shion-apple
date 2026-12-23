// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "ShionCore",
    platforms: [
        .macOS(.v26),
        .iOS(.v26)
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
