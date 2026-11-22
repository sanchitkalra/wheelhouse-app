// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "HelmAgents",
    platforms: [.macOS(.v14)],
    products: [.library(name: "HelmAgents", targets: ["HelmAgents"])],
    dependencies: [.package(path: "../HelmCore")],
    targets: [
        .target(name: "HelmAgents", dependencies: ["HelmCore"]),
        .testTarget(name: "HelmAgentsTests", dependencies: ["HelmAgents"],
                    resources: [.copy("Fixtures")]),
    ]
)
