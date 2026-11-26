// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "HelmReader",
    platforms: [.macOS(.v14)],
    products: [.library(name: "HelmReader", targets: ["HelmReader"])],
    dependencies: [.package(path: "../HelmCore"), .package(path: "../HelmUI")],
    targets: [
        .target(name: "HelmReader", dependencies: ["HelmCore", "HelmUI"], resources: [.copy("Resources/web")]),
        .testTarget(name: "HelmReaderTests", dependencies: ["HelmReader"]),
        .testTarget(name: "HelmReaderWebTests", dependencies: ["HelmReader", "HelmCore", "HelmUI"]),
    ]
)
