import SwiftUI
import AppKit

public enum WheelhouseSnapshotError: Error { case renderFailed }

public enum WheelhouseSnapshot {
    /// Renders `view` at `size` (points, 2x) in the given scheme on the themed chrome background; returns PNG data.
    @MainActor
    public static func render<V: View>(_ view: V, size: CGSize, scheme: ColorScheme) throws -> Data {
        let themed = view
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Theme.of(scheme).chrome.color)
            .wheelhouseTheme()
            .environment(\.colorScheme, scheme)
            .environment(\.wheelhouseFreezeMotion, true)   // deterministic frame: no mid-pulse capture
        let r = ImageRenderer(content: themed)
        r.scale = 2
        guard let cg = r.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { throw WheelhouseSnapshotError.renderFailed }
        return png
    }

    /// Output dir: $WHEELHOUSE_SNAPSHOT_DIR, else <repo>/artifacts/snapshots (repo found by walking up from this file).
    public static func outputDirectory(file: String = #filePath) -> URL {
        if let d = ProcessInfo.processInfo.environment["WHEELHOUSE_SNAPSHOT_DIR"], !d.isEmpty { return URL(fileURLWithPath: d, isDirectory: true) }
        var u = URL(fileURLWithPath: file)
        while u.path != "/", !FileManager.default.fileExists(atPath: u.appendingPathComponent("WHEELHOUSE_PLAN.md").path) { u.deleteLastPathComponent() }
        return u.appendingPathComponent("artifacts/snapshots", isDirectory: true)
    }
}
