// swift-tools-version: 6.4
import PackageDescription

var targets: [Target] = [
    .target(name: "Revision"),                                   // 纯 Swift，Linux 也能测
    .testTarget(name: "RevisionTests", dependencies: ["Revision"]),
]
#if os(macOS)
targets += [
    .target(name: "Trap"),                                       // 接住 AppKit 抛的 ObjC 异常，免得整个测试进程没了
    .target(name: "Pane", dependencies: ["Revision"]),
    .testTarget(name: "PaneTests", dependencies: ["Pane", "Revision", "Trap"]),
]
#endif

let package = Package(name: "TryMailEditing", platforms: [.macOS(.v26)], targets: targets)
