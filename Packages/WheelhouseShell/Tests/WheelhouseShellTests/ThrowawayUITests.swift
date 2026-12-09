import Testing
import SwiftUI
import Foundation
@testable import WheelhouseCore
import WheelhouseUI
@testable import WheelhouseShell

// docs/contracts/mt.md section 5. SwiftUI views cannot be introspected, so these check the pure models the views read, the
// model state the surfaces derive from, and (as for the other shortcuts) a few structural facts about the source.

@MainActor @Suite struct ThrowawayUITests {
    static let home = NSHomeDirectory()
    static let repo = Repo(id: "r1", name: "pay", path: home + "/code/pay", createdAt: 1)
    static let tw = Project(id: twID, repoId: "r1", name: "Throwaway", worktreePath: repo.path, createdAt: 1, lastActiveAt: 1)

    /// Throwaway project view data from the shared fixtures.
    static func data(days: [TimelineDay] = [], status: WorktreeStatus = WorktreeStatus(health: .ok, branch: "main")) -> ProjectViewData {
        let ov = ProjectOverview(project: tw, repo: repo, sessionCount: days.flatMap(\.sessions).count, lastActiveAt: 1, days: days, todos: [], resumeTargetId: nil)
        return ProjectViewData(overview: ov, inspection: ProjectInspection(status: status, docs: []), pullRequests: nil,
                               now: ProjectViewFixtures.now, calendar: ProjectViewFixtures.calendar, isArchived: false)
    }

    @Test func throwawayHeaderModel() {
        let h = ThrowawayHeaderModel(repo: Self.repo, inspection: ProjectInspection(status: WorktreeStatus(health: .ok, branch: "dev"), docs: []))
        #expect(h.badge == "Throwaway" && h.checkout == "Main checkout ~/code/pay" && h.branch == "dev", "current branch from inspection, never project.branch (NULL)")
        #expect(!h.showsArchive && !h.showsRename && !h.showsDocs)
        #expect(ThrowawayHeaderModel(repo: Self.repo, inspection: nil).branch == nil, "not loaded yet")
        #expect(ThrowawayHeaderModel(repo: Self.repo, inspection: ProjectInspection(status: WorktreeStatus(health: .ok, branch: nil), docs: [])).branch == nil, "detached")
        #expect(ThrowawayHeaderModel(repo: Self.repo, inspection: ProjectInspection(status: WorktreeStatus(health: .repoMissing, branch: "x"), docs: [])).branch == nil)
    }

    @Test func throwawayHasNoSideColumn() throws {
        // The side column (Todos, PRs) is omitted: the rendered view is measurably different from a real project's.
        var real = Self.data(); real.overview.project = Project(id: "p1", repoId: "r1", name: "Real", branch: "b", worktreePath: "/w", createdAt: 1, lastActiveAt: 1)
        let a = try WheelhouseSnapshot.render(ProjectView(data: Self.data(), actions: ProjectActions()), size: CGSize(width: 1100, height: 700), scheme: .dark)
        let b = try WheelhouseSnapshot.render(ProjectView(data: real, actions: ProjectActions()), size: CGSize(width: 1100, height: 700), scheme: .dark)
        #expect(a != b)
        let src = SourceFiles.text("ProjectView.swift")
        #expect(src.contains("!isThrowaway") && src.contains("ProjectSideColumn"))
    }

    @Test func throwawayNoteChipShown() throws {
        let clean = try WheelhouseSnapshot.render(ProjectView(data: Self.data(), actions: ProjectActions()), size: CGSize(width: 1100, height: 700), scheme: .dark)
        let dirty = try WheelhouseSnapshot.render(ProjectView(data: Self.data(status: WorktreeStatus(health: .ok, branch: "main", isDirty: true)), actions: ProjectActions()), size: CGSize(width: 1100, height: 700), scheme: .dark)
        #expect(clean != dirty, "the warning chip (glyph + text) changes the render")
        var archived = Self.data(); archived.isArchived = true
        #expect(try WheelhouseSnapshot.render(ProjectView(data: archived, actions: ProjectActions()), size: CGSize(width: 1100, height: 700), scheme: .dark) != clean)
    }

    @Test func throwawayEmptyState() {
        let src = SourceFiles.text("ProjectTimeline.swift")
        #expect(src.contains("No throwaway sessions"))
        #expect(src.contains("Start one with New Throwaway Session ⇧⌘N. It runs in your main checkout, on its current branch."))
    }

    @Test func throwawayCardHasMove() throws {
        let src = SourceFiles.text("ProjectTimeline.swift")
        #expect(src.contains("isThrowaway && !data.isArchived ? { actions.onMoveSession(s.id) } : nil"), "only throwaway cards get the action")
        #expect(src.contains("ThrowawayGlyph.move"))
    }

    @Test func realProjectCardHasNoMove() {
        let src = SourceFiles.text("ProjectTimeline.swift")
        #expect(src.contains("onMove: data.overview.project.isThrowaway"), "the move closure is nil unless the project is a throwaway")
        #expect(src.contains("var onMove: (() -> Void)? = nil"), "default: no Move item, no hover button")
    }

    @Test func moveListSameRepoLiveOnly() throws {
        let e = try ShellEnv(); try e.makeThrowaway()
        try e.store.archiveProject(id: "p2", now: e.t0 + 90); e.model.refresh()
        let req = MoveSessionRequest(id: "s1", title: "Fix", repoName: "pay", repoPath: "/code/pay")
        let m = MoveSessionModel(request: req, snapshot: e.model.snapshot)
        #expect(m.targets.map(\.id) == ["p1"], "live, same repo, not the throwaway, not archived, not another repo's")
        #expect(m.chosen?.id == "p1")
        var m2 = m; m2.step(1); #expect(m2.selection == 0, "clamped, no wrap"); m2.step(-1); #expect(m2.selection == 0)
        #expect(m.caveat == "Only the session moves. It keeps working in /code/pay; no files are moved.")
    }

    @Test func moveEmptyCopy() throws {
        let e = try ShellEnv(); try e.makeThrowaway()
        try e.store.archiveProject(id: "p1", now: e.t0 + 90); try e.store.archiveProject(id: "p2", now: e.t0 + 90); e.model.refresh()
        let m = MoveSessionModel(request: MoveSessionRequest(id: "s1", title: "Fix", repoName: "pay", repoPath: "/code/pay"), snapshot: e.model.snapshot)
        #expect(m.targets.isEmpty && m.chosen == nil)
        #expect(m.emptyText == "No other live projects in pay. Create one with New project ⌘N.")
        var m2 = m; m2.step(1); #expect(m2.chosen == nil)
    }

    @Test func throwawayStatusBarBranch() async throws {
        let e = try ShellEnv(); try e.makeThrowaway(); await e.settle()
        e.git.statuses["/code/pay"] = WorktreeStatus(health: .ok, branch: "dev")
        await e.selectStably(twID)
        #expect(await eventually { e.model.inspection?.status.branch == "dev" }, "inspection of the throwaway loads the checkout's branch")
        let info = e.model.statusInfo(fixture: false)
        #expect(info.repo == "pay" && info.branch == "dev", "the current branch from inspection; project.branch is NULL")
    }

    @Test func throwawayMissingRepoBanner() throws {
        let b = try #require(ProjectFormat.banner(.repoMissing, project: Self.tw, repo: Self.repo, defaultBranch: nil))
        #expect(b.title == "Repository not found" && b.action == "Locate repository…")
        // the health mapping for a throwaway only ever yields repoMissing/notAGitRepo (no worktree banner, no Recreate)
        let d = Self.data(status: WorktreeStatus(health: .repoMissing))
        #expect(try WheelhouseSnapshot.render(ProjectView(data: d, actions: ProjectActions()), size: CGSize(width: 1100, height: 700), scheme: .dark) != WheelhouseSnapshot.render(ProjectView(data: Self.data(), actions: ProjectActions()), size: CGSize(width: 1100, height: 700), scheme: .dark))
    }

    @Test func countsExcludeThrowaway() throws {
        let e = try ShellEnv(); try e.makeThrowaway()
        #expect(e.model.snapshot.liveCount == 3 && e.model.snapshot.groups.first { $0.id == "r1" }?.projectCount == 2)
        let src = SourceFiles.text("SidebarView.swift")
        #expect(src.contains("liveCount: g.projectCount") && !src.contains("liveCount: g.live.count"), "repo header count")
    }

    @Test func railBadgeName() throws {
        let src = SourceFiles.text("SidebarView.swift")
        #expect(src.contains("\\(Throwaway.displayName) · \\(g.repo.name)"), "rail badge a11y name: Throwaway · <repo>")
        let e = try ShellEnv(); try e.makeThrowaway()
        #expect(e.model.snapshot.groups.first { $0.id == "r1" }?.live.first?.id == twID, "first in its group")
    }

    @Test func contextMenuStartsThrowaway() {
        let side = SourceFiles.text("SidebarView.swift"), rows = (try? String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("WheelhouseUI/Sources/WheelhouseUI/SidebarRows.swift"), encoding: .utf8)) ?? ""
        #expect(side.contains("onNewThrowaway: { model.openThrowawayPicker(repoID: g.repo.id) }"), "repo header and every project row of the repo")
        #expect(rows.contains("Button(\"New Throwaway Session\", action: onNewThrowaway)"))
        #expect(rows.components(separatedBy: "New Throwaway Session").count - 1 >= 2, "both the header and the row menu")
    }
}
