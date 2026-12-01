// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "WheelhouseReader",
    platforms: [.macOS(.v14)],
    products: [.library(name: "WheelhouseReader", targets: ["WheelhouseReader"])],
    dependencies: [.package(path: "../WheelhouseCore"), .package(path: "../WheelhouseUI")],
    targets: [
        .target(name: "WheelhouseReader", dependencies: ["WheelhouseCore", "WheelhouseUI"], resources: [.copy("Resources/web")]),
        .testTarget(name: "WheelhouseReaderTests", dependencies: ["WheelhouseReader"]),
        .testTarget(name: "WheelhouseReaderWebTests", dependencies: ["WheelhouseReader", "WheelhouseCore", "WheelhouseUI"]),
    ]
)
