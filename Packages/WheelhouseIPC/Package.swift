// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "WheelhouseIPC",
    platforms: [.macOS(.v14)],
    // One product holds both so project.yml needs no change: wheelhoused imports WheelhouseDaemon,
    // the Wheelhouse app imports WheelhouseIPC. wheelhouse-hook does not import either (see Apps/wheelhouse-hook).
    products: [.library(name: "WheelhouseIPC", targets: ["WheelhouseIPC", "WheelhouseDaemon"])],
    dependencies: [.package(path: "../WheelhouseAgents")],
    targets: [
        .target(name: "WheelhouseIPC"),
        .target(name: "WheelhouseDaemon", dependencies: ["WheelhouseIPC", "WheelhouseAgents"]),
        .testTarget(name: "WheelhouseIPCTests", dependencies: ["WheelhouseIPC", "WheelhouseDaemon"]),
    ]
)
