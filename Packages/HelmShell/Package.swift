// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "HelmShell",
    platforms: [.macOS(.v14)],
    products: [.library(name: "HelmShell", targets: ["HelmShell"])],
    dependencies: [.package(path: "../HelmCore"), .package(path: "../HelmUI"), .package(path: "../HelmTerminal"), .package(path: "../HelmAgents"), .package(path: "../HelmReader")],
    targets: [
        .target(name: "HelmShell", dependencies: ["HelmCore", "HelmUI", "HelmTerminal", "HelmAgents", "HelmReader"]),
        .testTarget(name: "HelmShellTests", dependencies: ["HelmShell"]),
    ]
)
