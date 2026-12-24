// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "Boom", platforms: [.macOS(.v26)], targets: [.testTarget(name: "OldTests"), .testTarget(name: "NewTests")])
