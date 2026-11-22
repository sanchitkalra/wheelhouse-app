// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "HelmIPC",
    platforms: [.macOS(.v14)],
    products: [.library(name: "HelmIPC", targets: ["HelmIPC"])],
    
    targets: [
        .target(name: "HelmIPC"),
        .testTarget(name: "HelmIPCTests", dependencies: ["HelmIPC"]),
    ]
)
