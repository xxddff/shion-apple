// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "Paste", platforms: [.macOS("26.0")],
    dependencies: [.package(path: "../Prose")],
    targets: [.executableTarget(name: "Paste", dependencies: [.product(name: "Prose", package: "Prose")])]
)
