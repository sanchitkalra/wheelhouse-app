import Testing
import SwiftUI
import Foundation
@testable import WheelhouseCore
import WheelhouseUI
@testable import WheelhouseShell

// docs/contracts/mt.md section 8 snapshots (dark + light where listed). No design frame: judged against tokens and frames 1 and 8.

@MainActor @Suite struct ThrowawaySnapshotTests {
    func write<V: View>(_ v: V, _ file: String, scheme: ColorScheme, size: CGSize) throws {
        let png = try WheelhouseSnapshot.render(v, size: size, scheme: scheme)
        let dir = WheelhouseSnapshot.outputDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent(file))
        #expect(png.count > 10_000, "\(file) rendered suspiciously small")
    }
    nonisolated static let schemes: [(ColorScheme, String)] = [(.dark, "dark"), (.light, "light")]
    func env() throws -> ShellEnv {
        let e = try ShellEnv(); try e.makeThrowaway()
        try e.addSession("sw", project: twID, state: .waiting)
        e.model.refresh(); return e
    }

    @Test(arguments: schemes) func sidebarThrowaway(scheme: ColorScheme, tag: String) throws {
        let e = try env()
        try write(SidebarView(model: e.model, scrolls: false).frame(width: 280), "sidebar-throwaway-\(tag).png", scheme: scheme, size: CGSize(width: 280, height: 600))
    }

    @Test func railThrowaway() throws {
        let e = try env()
        try write(RailView(model: e.model).frame(width: 52), "rail-throwaway-dark.png", scheme: .dark, size: CGSize(width: 52, height: 600))
    }

    @Test func throwawayViewEmpty() throws {
        try write(ProjectView(data: ThrowawayUITests.data(), actions: ProjectActions()), "throwaway-view-empty-dark.png", scheme: .dark, size: CGSize(width: 1100, height: 700))
    }

    @Test func throwawayViewSessionsDirty() throws {
        let d = ThrowawayUITests.data(days: ProjectViewFixtures.days(), status: WorktreeStatus(health: .ok, branch: "feature/retry", isDirty: true))
        try write(ProjectView(data: d, actions: ProjectActions()), "throwaway-view-sessions-dirty-dark.png", scheme: .dark, size: CGSize(width: 1100, height: 700))
    }

    @Test func agentPickerThrowawayDirty() throws {
        let note = ThrowawayNote(path: NSHomeDirectory() + "/code/pay", status: WorktreeStatus(health: .ok, branch: "main", isDirty: true))
        let v = AgentPickerSheet(agents: [claude, codex, pi], looking: false, project: "pay", throwawayNote: note, onChoose: { _, _ in }, onCancel: {})
        try write(v, "agent-picker-throwaway-dirty-dark.png", scheme: .dark, size: CGSize(width: 480, height: 360))
    }

    @Test func moveSessionSheet() throws {
        let e = try env()
        let m = MoveSessionModel(request: MoveSessionRequest(id: "sw", title: "Fake agent 1", repoName: "pay", repoPath: "/code/pay"), snapshot: e.model.snapshot)
        try write(MoveSessionSheet(model: m, onMove: { _ in }, onCancel: {}), "move-session-sheet-dark.png", scheme: .dark, size: CGSize(width: 480, height: 320))
    }
}
