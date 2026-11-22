// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "HelmUI",
    platforms: [.macOS(.v14)],
    products: [.library(name: "HelmUI", targets: ["HelmUI"])],
    dependencies: [.package(path: "../HelmCore")],
    targets: [
        .target(name: "HelmUI", dependencies: [.product(name: "HelmCore", package: "HelmCore")],
                resources: [.copy("Resources/Fonts"), .copy("Resources/beacon.png")]),
        .testTarget(name: "HelmUITests", dependencies: ["HelmUI"]),
    ]
)
