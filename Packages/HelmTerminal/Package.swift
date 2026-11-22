// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "HelmTerminal",
    platforms: [.macOS(.v14)],
    products: [.library(name: "HelmTerminal", targets: ["HelmTerminal"])],
    
    targets: [
        .target(name: "HelmTerminal"),
        .testTarget(name: "HelmTerminalTests", dependencies: ["HelmTerminal"]),
    ]
)
