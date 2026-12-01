// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "WheelhouseAgents",
    platforms: [.macOS(.v14)],
    products: [.library(name: "WheelhouseAgents", targets: ["WheelhouseAgents"])],
    dependencies: [.package(path: "../WheelhouseCore")],
    targets: [
        .target(name: "WheelhouseAgents", dependencies: ["WheelhouseCore"]),
        .testTarget(name: "WheelhouseAgentsTests", dependencies: ["WheelhouseAgents"],
                    resources: [.copy("Fixtures")]),
    ]
)
