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
        .package(url: "https://github.com/thesysdev/openui.git", exact: "1.3.1"),
        .package(url: "https://github.com/square/Valet.git", from: "5.1.1"),
        .package(url: "https://github.com/tus/TUSKit.git", from: "3.7.0"),
        .package(url: "https://github.com/gonzalezreal/textual.git", from: "0.5.0"),
        // Pin the same renderer used by Textual for layout preflight.
        .package(url: "https://github.com/gonzalezreal/swiftui-math", exact: "0.1.0")
    ],
    targets: [
        .target(
            name: "ShionMacSystem",
            dependencies: [
                .product(name: "ShionProtocol", package: "ShionCore"),
                .product(name: "ShionKit", package: "ShionCore"),
                .product(name: "Valet", package: "Valet"),
                .product(name: "TUSKit", package: "TUSKit")
            ],
            path: "Sources/ShionMacSystem"
        ),
        .target(
            name: "ShionUI",
            dependencies: [
                .product(name: "ShionProtocol", package: "ShionCore"),
                .product(name: "ShionKit", package: "ShionCore"),
                "ShionMacSystem",
                .product(name: "OpenUI", package: "openui"),
                .product(name: "OpenUILang", package: "openui"),
                .product(name: "OpenUIIntelligentUI", package: "openui"),
                .product(name: "Textual", package: "textual"),
                .product(name: "SwiftUIMath", package: "swiftui-math")
            ],
            path: "Sources/ShionUI",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "ShionUITests",
            dependencies: [
                .product(name: "ShionProtocol", package: "ShionCore"),
                .product(name: "ShionKit", package: "ShionCore"),
                "ShionMacSystem",
                "ShionUI"
            ],
            path: "Tests/ShionUITests"
        )
    ]
)
