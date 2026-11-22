// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "HelmIPC",
    platforms: [.macOS(.v14)],
    // One product holds both so project.yml needs no change: helmd imports HelmDaemon,
    // the Helm app imports HelmIPC. helm-hook does not import either (see Apps/helm-hook).
    products: [.library(name: "HelmIPC", targets: ["HelmIPC", "HelmDaemon"])],
    dependencies: [.package(path: "../HelmAgents")],
    targets: [
        .target(name: "HelmIPC"),
        .target(name: "HelmDaemon", dependencies: ["HelmIPC", "HelmAgents"]),
        .testTarget(name: "HelmIPCTests", dependencies: ["HelmIPC", "HelmDaemon"]),
    ]
)
