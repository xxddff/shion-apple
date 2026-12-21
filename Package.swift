// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "ShionApple",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v26),
        .iOS(.v26)
    ],
    products: [
        .library(name: "ShionProtocol", targets: ["ShionProtocol"]),
        .library(name: "ShionKit", targets: ["ShionKit"]),
        .library(name: "ShionUI", targets: ["ShionUI"])
    ],
    dependencies: [
        .package(url: "https://github.com/thesysdev/openui.git", exact: "1.3.1"),
        .package(url: "https://github.com/square/Valet.git", from: "5.1.1"),
        .package(url: "https://github.com/tus/TUSKit.git", from: "3.7.0"),
        .package(url: "https://github.com/gonzalezreal/textual.git", from: "0.5.0"),
        // Pin the same renderer used by Textual for layout preflight.
        .package(url: "https://github.com/gonzalezreal/swiftui-math", exact: "0.1.0")
    ],
    targets: [
        .target(
            name: "ShionProtocol",
            path: "Sources/ShionProtocol"
        ),
        .target(
            name: "ShionKit",
            dependencies: [
                "ShionProtocol",
                .product(name: "Valet", package: "Valet"),
                .product(name: "TUSKit", package: "TUSKit")
            ],
            path: "Sources/ShionKit",
            resources: [
                .process("Resources")
            ]
        ),
        .target(
            name: "ShionUI",
            dependencies: [
                "ShionProtocol",
                "ShionKit",
                .product(name: "OpenUI", package: "openui"),
                .product(name: "OpenUILang", package: "openui"),
                .product(name: "OpenUIIntelligentUI", package: "openui"),
                .product(name: "Textual", package: "textual"),
                .product(name: "SwiftUIMath", package: "swiftui-math")
            ],
            path: "Sources/ShionUI"
        ),
        .testTarget(
            name: "ShionProtocolTests",
            dependencies: ["ShionProtocol", "ShionKit"],
            path: "Tests/ShionProtocolTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "ShionUITests",
            dependencies: [
                "ShionProtocol", "ShionKit", "ShionUI",
                .product(name: "OpenUI", package: "openui"),
                .product(name: "OpenUILang", package: "openui"),
                .product(name: "OpenUIIntelligentUI", package: "openui")
            ],
            path: "Tests/ShionUITests"
        )
    ]
)
