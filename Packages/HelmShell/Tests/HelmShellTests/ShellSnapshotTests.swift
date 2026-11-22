import Testing
import SwiftUI
import Foundation
import HelmCore
import HelmUI
@testable import HelmShell

@MainActor
struct ShellSnapshotTests {
    @Test(arguments: [(ColorScheme.dark, "shell-dark.png"), (ColorScheme.light, "shell-light.png")])
    func renderShell(scheme: ColorScheme, file: String) throws {
        let now = 1_800_000_000
        let name = "helm.snap.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name) ?? .standard
        defer { d.removePersistentDomain(forName: name) }
        let model = ShellModel(defaults: d, sessions: StaticSession.samples, snapshot: .sample(now: now), now: now)
        let png = try HelmSnapshot.render(RootShell(model: model, fixtureContent: true), size: CGSize(width: 1440, height: 900), scheme: scheme)
        let dir = HelmSnapshot.outputDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent(file))
        #expect(png.count > 10_000)
    }
}
