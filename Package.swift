// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "ShionApple",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(name: "ShionMacSystem", targets: ["ShionMacSystem"]),
        .library(name: "ShionUI", targets: ["ShionUI"])
    ],
    dependencies: [
        .package(name: "ShionCore", path: "Core"),
        .package(path: "Prose"),
        .package(url: "https://github.com/gonzalezreal/swiftui-math", exact: "0.1.0")
    ],
    targets: [
        .target(
            name: "ShionMacSystem",
            dependencies: [
                .product(name: "ShionKit", package: "ShionCore")
            ],
            path: "Sources/ShionMacSystem"
        ),
        .target(
            name: "ShionUI",
            dependencies: [
                .product(name: "ShionKit", package: "ShionCore"),
                .product(name: "Prose", package: "Prose"),
                .product(name: "SwiftUIMath", package: "swiftui-math"),
                "ShionMacSystem"
            ],
            path: "Sources/ShionUI",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "ShionMacSystemTests",
            dependencies: [
                .product(name: "ShionProtocol", package: "ShionCore"),
                .product(name: "ShionKit", package: "ShionCore"),
                "ShionMacSystem"
            ],
            path: "Tests/ShionMacSystemTests"
        ),
        .testTarget(
            name: "ShionUITests",
            dependencies: [
                .product(name: "ShionKit", package: "ShionCore"),
                .product(name: "Prose", package: "Prose"),
                .product(name: "SwiftUIMath", package: "swiftui-math"),
                "ShionMacSystem",
                "ShionUI"
            ],
            path: "Tests/ShionUITests"
        )
    ]
)
