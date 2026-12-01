import Testing
import SwiftUI
import Foundation
import WheelhouseCore
import WheelhouseUI
@testable import WheelhouseShell

@MainActor
struct ShellSnapshotTests {
    @Test(arguments: [(ColorScheme.dark, "shell-dark.png"), (ColorScheme.light, "shell-light.png")])
    func renderShell(scheme: ColorScheme, file: String) throws {
        let now = 1_800_000_000
        let name = "wheelhouse.snap.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name) ?? .standard
        defer { d.removePersistentDomain(forName: name) }
        let model = ShellModel(defaults: d, sessions: StaticSession.samples, snapshot: .sample(now: now), now: now)
        let png = try WheelhouseSnapshot.render(RootShell(model: model, fixtureContent: true), size: CGSize(width: 1440, height: 900), scheme: scheme)
        let dir = WheelhouseSnapshot.outputDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent(file))
        #expect(png.count > 10_000)
    }
}

@MainActor
struct SplitSnapshotTests {
    /// Frame 2: two panes (one a subagent) + open terminal dock.
    @Test(arguments: [(ColorScheme.dark, "shell-split-dark.png"), (ColorScheme.light, "shell-split-light.png")])
    func renderSplit(scheme: ColorScheme, file: String) throws {
        let now = 1_800_000_000
        let name = "wheelhouse.snap.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name) ?? .standard
        defer { d.removePersistentDomain(forName: name) }
        let model = ShellModel(defaults: d, sessions: StaticSession.samples, snapshot: .sample(now: now), now: now)
        model.layout.dockOpen = true
        model.layout.readerOpen = false
        model.center = CenterLayout(tabs: [.session("s1"), .session("s2"), .session("s3")], panes: [.session("s1"), .session("sub1")])
        let png = try WheelhouseSnapshot.render(RootShell(model: model, fixtureContent: true), size: CGSize(width: 1440, height: 900), scheme: scheme)
        let dir = WheelhouseSnapshot.outputDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent(file))
        #expect(png.count > 10_000)
    }
}
