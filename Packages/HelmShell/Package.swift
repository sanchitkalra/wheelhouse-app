// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "HelmShell",
    platforms: [.macOS(.v14)],
    products: [.library(name: "HelmShell", targets: ["HelmShell"])],
    dependencies: [.package(path: "../HelmCore"), .package(path: "../HelmUI"), .package(path: "../HelmTerminal")],
    targets: [
        .target(name: "HelmShell", dependencies: ["HelmCore", "HelmUI", "HelmTerminal"]),
        .testTarget(name: "HelmShellTests", dependencies: ["HelmShell"]),
    ]
)
