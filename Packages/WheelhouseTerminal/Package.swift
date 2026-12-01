// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "WheelhouseTerminal",
    platforms: [.macOS(.v14)],
    products: [.library(name: "WheelhouseTerminal", targets: ["WheelhouseTerminal"])],
    targets: [
        // Built by `make ghosttykit` from the pinned commit in vendor/ghostty.
        .binaryTarget(name: "GhosttyKit", path: "../../vendor/ghostty/macos/GhosttyKit.xcframework"),
        .target(
            name: "WheelhouseTerminal", dependencies: ["GhosttyKit"],
            linkerSettings: [.linkedFramework("Metal"), .linkedFramework("QuartzCore"), .linkedFramework("AppKit"),
                             .linkedFramework("CoreText"), .linkedFramework("CoreGraphics"), .linkedFramework("IOSurface"),
                             .linkedFramework("Carbon"), .linkedLibrary("c++")]),
        .testTarget(name: "WheelhouseTerminalTests", dependencies: ["WheelhouseTerminal"]),
    ],
    swiftLanguageModes: [.v5] // ponytail: C-callback heavy wrapper, strict concurrency later
)
