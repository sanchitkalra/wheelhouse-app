// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "HelmUI",
    platforms: [.macOS(.v14)],
    products: [.library(name: "HelmUI", targets: ["HelmUI"])],
    
    targets: [
        .target(name: "HelmUI"),
        .testTarget(name: "HelmUITests", dependencies: ["HelmUI"]),
    ]
)
