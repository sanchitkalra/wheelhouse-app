// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "HelmCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "HelmCore", targets: ["HelmCore"])],
    
    targets: [
        .target(name: "HelmCore"),
        .testTarget(name: "HelmCoreTests", dependencies: ["HelmCore"]),
    ]
)
