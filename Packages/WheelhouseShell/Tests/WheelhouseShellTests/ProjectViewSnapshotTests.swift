import Testing
import SwiftUI
import Foundation
import WheelhouseCore
import WheelhouseUI
@testable import WheelhouseShell

/// Render checks for the M4 surfaces; PNGs land in WHEELHOUSE_SNAPSHOT_DIR for ui-polisher.
@MainActor
struct ProjectViewSnapshotTests {
    func write<V: View>(_ v: V, _ file: String, scheme: ColorScheme, size: CGSize = CGSize(width: 1440, height: 900)) throws {
        let png = try WheelhouseSnapshot.render(v, size: size, scheme: scheme)
        let dir = WheelhouseSnapshot.outputDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent(file))
        #expect(png.count > 10_000, "\(file) rendered suspiciously small")
    }
    nonisolated static let schemes: [(ColorScheme, String)] = [(.dark, "dark"), (.light, "light")]

    @Test(arguments: schemes) func projectLive(scheme: ColorScheme, tag: String) throws {
        try write(ProjectView(data: ProjectViewFixtures.live(), actions: ProjectActions()), "project-live-\(tag).png", scheme: scheme)
    }
    @Test(arguments: schemes) func projectArchived(scheme: ColorScheme, tag: String) throws {
        try write(ProjectView(data: ProjectViewFixtures.archived(), actions: ProjectActions()), "project-archived-\(tag).png", scheme: scheme)
    }
    @Test(arguments: schemes) func bannerWorktreeMissing(scheme: ColorScheme, tag: String) throws {
        try write(ProjectView(data: ProjectViewFixtures.bannerWorktreeMissing(), actions: ProjectActions()), "project-banner-worktree-missing-\(tag).png", scheme: scheme)
    }
    @Test func emptyTimelineAndUnavailablePRsRender() throws {
        var d = ProjectViewFixtures.live()
        d.overview.days = []; d.overview.todos = []; d.overview.resumeTargetId = nil; d.overview.sessionCount = 0
        d.pullRequests = .unavailable(.notSignedIn)
        try write(ProjectView(data: d, actions: ProjectActions()), "project-live-empty-dark.png", scheme: .dark)
        d.pullRequests = nil   // loading: nothing, still renders
        try write(ProjectView(data: d, actions: ProjectActions()), "project-live-loading-dark.png", scheme: .dark)
    }
    @Test(arguments: [WorktreeHealth.repoMissing, .notAGitRepo, .branchMissing]) func otherBannersRender(h: WorktreeHealth) throws {
        var d = ProjectViewFixtures.live(health: h); d.error = "Git failed: fatal: boom"; d.defaultBranch = "main"
        try write(ProjectView(data: d, actions: ProjectActions()), "project-banner-\(h)-dark.png", scheme: .dark)
    }

    @Test func newProjectSheetWithBranchExistsConflict() async throws {
        let e = try ShellEnv()
        e.git.branches["/code/pay"] = ["main", "bio-kyc-retry-flow"]
        e.model.newProject()
        let s = try #require(e.model.newProjectSheet)
        s.name = "Bio-KYC retry flow"
        _ = await s.advance(); _ = await s.advance()
        #expect(s.step == .worktree && s.conflicts == [.branchExists("bio-kyc-retry-flow")])
        try write(NewProjectSheet(model: s, onCancel: {}, onCreated: { _ in }), "new-project-sheet-dark.png", scheme: .dark, size: CGSize(width: 520, height: 480))
    }

    @Test(arguments: schemes) func sidebarTodos(scheme: ColorScheme, tag: String) throws {
        let e = try ShellEnv()
        e.model.addTodo(text: "Backfill dead-lettered callbacks", linkToShown: false)
        e.model.addTodo(text: "Alert threshold for #kyc-ops", linkToShown: false)
        let done = try #require(e.model.snapshot.todos.last?.id)
        e.model.toggleTodo(done)
        e.model.section = "todos"
        try write(SidebarView(model: e.model, scrolls: false).frame(width: 280), "sidebar-todos-\(tag).png", scheme: scheme, size: CGSize(width: 280, height: 600))
    }

    @Test func sidebarTodosEmptyState() throws {
        let e = try ShellEnv()
        e.model.section = "todos"
        try write(SidebarView(model: e.model, scrolls: false).frame(width: 280), "sidebar-todos-empty-dark.png", scheme: .dark, size: CGSize(width: 280, height: 600))
    }

    @Test func projectsDifferBetweenLiveAndArchived() throws {
        let live = try WheelhouseSnapshot.render(ProjectView(data: ProjectViewFixtures.live(), actions: ProjectActions()), size: CGSize(width: 1440, height: 900), scheme: .dark)
        let arch = try WheelhouseSnapshot.render(ProjectView(data: ProjectViewFixtures.archived(), actions: ProjectActions()), size: CGSize(width: 1440, height: 900), scheme: .dark)
        #expect(live != arch)
        let light = try WheelhouseSnapshot.render(ProjectView(data: ProjectViewFixtures.live(), actions: ProjectActions()), size: CGSize(width: 1440, height: 900), scheme: .light)
        #expect(live != light)
    }
}
