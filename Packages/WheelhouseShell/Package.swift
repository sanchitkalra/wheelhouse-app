// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "WheelhouseShell",
    platforms: [.macOS(.v14)],
    products: [.library(name: "WheelhouseShell", targets: ["WheelhouseShell"])],
    dependencies: [.package(path: "../WheelhouseCore"), .package(path: "../WheelhouseUI"), .package(path: "../WheelhouseTerminal"), .package(path: "../WheelhouseAgents"), .package(path: "../WheelhouseReader")],
    targets: [
        .target(name: "WheelhouseShell", dependencies: ["WheelhouseCore", "WheelhouseUI", "WheelhouseTerminal", "WheelhouseAgents", "WheelhouseReader"]),
        .testTarget(name: "WheelhouseShellTests", dependencies: ["WheelhouseShell"]),
    ]
)
