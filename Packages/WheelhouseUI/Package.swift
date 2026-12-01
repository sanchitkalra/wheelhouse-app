// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "WheelhouseUI",
    platforms: [.macOS(.v14)],
    products: [.library(name: "WheelhouseUI", targets: ["WheelhouseUI"])],
    dependencies: [.package(path: "../WheelhouseCore")],
    targets: [
        .target(name: "WheelhouseUI", dependencies: [.product(name: "WheelhouseCore", package: "WheelhouseCore")],
                resources: [.copy("Resources/Fonts"), .copy("Resources/beacon.png")]),
        .testTarget(name: "WheelhouseUITests", dependencies: ["WheelhouseUI"]),
    ]
)
