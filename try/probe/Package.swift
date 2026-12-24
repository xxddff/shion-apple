// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "FolderProbe",
    platforms: [.macOS(.v26)],
    dependencies: [.package(name: "ShionApple", path: "../..")],
    targets: [.executableTarget(name: "FolderProbe", dependencies: [.product(name: "ShionMacSystem", package: "ShionApple")])]
)
