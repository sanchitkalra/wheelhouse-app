// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "HelmTerminal",
    platforms: [.macOS(.v14)],
    products: [.library(name: "HelmTerminal", targets: ["HelmTerminal"])],
    targets: [
        // Built by `make ghosttykit` from the pinned commit in vendor/ghostty.
        .binaryTarget(name: "GhosttyKit", path: "../../vendor/ghostty/macos/GhosttyKit.xcframework"),
        .target(
            name: "HelmTerminal", dependencies: ["GhosttyKit"],
            linkerSettings: [.linkedFramework("Metal"), .linkedFramework("QuartzCore"), .linkedFramework("AppKit"),
                             .linkedFramework("CoreText"), .linkedFramework("CoreGraphics"), .linkedFramework("IOSurface"),
                             .linkedFramework("Carbon"), .linkedLibrary("c++")]),
        .testTarget(name: "HelmTerminalTests", dependencies: ["HelmTerminal"]),
    ],
    swiftLanguageModes: [.v5] // ponytail: C-callback heavy wrapper, strict concurrency later
)
