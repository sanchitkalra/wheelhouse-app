// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "WheelhouseCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "WheelhouseCore", targets: ["WheelhouseCore"])],
    dependencies: [.package(url: "https://github.com/groue/GRDB.swift", exact: "7.9.0")],
    targets: [
        .target(name: "WheelhouseCore", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "WheelhouseCoreTests", dependencies: ["WheelhouseCore"]),
    ]
)
