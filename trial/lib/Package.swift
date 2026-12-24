// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Lib", platforms: [.macOS(.v26)],
    dependencies: [.package(name: "ShionApple", path: "../..")],
    targets: [.executableTarget(name: "Lib", dependencies: [.product(name: "ShionMacSystem", package: "ShionApple")], path: "Sources")]
)
