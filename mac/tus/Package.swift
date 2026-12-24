// swift-tools-version: 6.2
import PackageDescription
import Foundation
// TUSKIT=main 时用还没发布的主分支，不然用最新的正式版
let tuskit: Package.Dependency = ProcessInfo.processInfo.environment["TUSKIT"] == "main"
    ? .package(url: "https://github.com/tus/TUSKit", branch: "main")
    : .package(url: "https://github.com/tus/TUSKit", exact: "3.7.1")
let package = Package(name: "TusTry", platforms: [.macOS("26.0")], dependencies: [tuskit],
    targets: [.executableTarget(name: "TusTry", dependencies: [.product(name: "TUSKit", package: "TUSKit")])])
