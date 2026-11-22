// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "HelmCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "HelmCore", targets: ["HelmCore"])],
    dependencies: [.package(url: "https://github.com/groue/GRDB.swift", exact: "7.9.0")],
    targets: [
        .target(name: "HelmCore", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "HelmCoreTests", dependencies: ["HelmCore"]),
    ]
)
