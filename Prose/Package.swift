// swift-tools-version: 6.4
import PackageDescription

// 把 Markdown 解析成一棵树，给界面去画。不碰 AppKit，所以 Linux 上也能编、能测。
let package = Package(
    name: "Prose",
    platforms: [.macOS(.v26)],
    products: [.library(name: "Prose", targets: ["Prose"])],
    dependencies: [.package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.9.0")],
    targets: [
        .target(name: "Prose", dependencies: [.product(name: "Markdown", package: "swift-markdown")]),
        .testTarget(name: "ProseTests", dependencies: ["Prose"]),
    ]
)
