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
        .package(name: "ShionCore", path: "Core")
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
                "ShionMacSystem"
            ],
            path: "Sources/ShionUI",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "ShionUITests",
            dependencies: [
                .product(name: "ShionKit", package: "ShionCore"),
                "ShionMacSystem",
                "ShionUI"
            ],
            path: "Tests/ShionUITests"
        )
    ]
)
