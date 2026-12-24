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
        // project.yml builds the real app. Its own files are compiled here too, so a pull request that skips the
        // installer still fails when Core or ShionUI changes in a way the app cannot use.
        .executableTarget(
            name: "ShionReborn",
            dependencies: [
                .product(name: "ShionKit", package: "ShionCore"),
                "ShionMacSystem",
                "ShionUI"
            ],
            path: "Apps/ShionMac",
            exclude: ["Info.plist", "en.lproj", "ja.lproj", "zh-Hans.lproj"],
            // SWIFT_APPROACHABLE_CONCURRENCY in project.yml
            swiftSettings: [.enableUpcomingFeature("InferIsolatedConformances"), .enableUpcomingFeature("NonisolatedNonsendingByDefault")]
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
