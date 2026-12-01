import Testing
import Foundation
import WheelhouseCore
import WheelhouseReader
@testable import WheelhouseShell

/// docs/contracts/m4.md sections 4, 5 and 7: selection, archive, resume, health banners, ⌘N, per-project dock.
@MainActor
struct ProjectModelContractTests {
    // MARK: selection / loading
    @Test func selectingProjectLoadsOverviewInspectionAndPullRequests() async throws {
        let e = try ShellEnv(prs: .unavailable(.noGitHubRemote))
        #expect(e.model.overview?.project.id == "p1")
        await e.loaded()
        #expect(e.model.inspection?.status.health == .ok)
        #expect(e.model.pullRequests == .unavailable(.noGitHubRemote))
        e.model.select(projectID: "p3")
        #expect(e.model.overview?.project.id == "p3" && e.model.overview?.repo.id == "r2")
        #expect(e.model.shownProject?.project.id == "p3")
    }

    @Test func pullRequestsAreNilWhileLoadingAfterSelect() async throws {
        let e = try ShellEnv()
        await e.loaded()
        e.model.select(projectID: "p2")
        #expect(e.model.inspection == nil && e.model.pullRequests == nil)   // loading: nothing shown, no stale data of p1
        await e.loaded()
        #expect(e.model.pullRequests == .list([]))
    }

    @Test func inspectionNotReloadedOnEveryRefresh() async throws {
        let e = try ShellEnv()
        await e.loaded()
        e.setHealth(.worktreeMissing)            // would be seen by any re-inspection
        for _ in 0..<5 { e.model.refresh() }
        try await Task.sleep(for: .milliseconds(150))
        #expect(e.model.inspection?.status.health == .ok)
        e.model.loadInspection()                 // explicit reload (app activation) does pick it up
        await e.until { e.model.inspection?.status.health == .worktreeMissing }
        #expect(e.model.inspection?.status.health == .worktreeMissing)
    }

    @Test func projectViewDataCarriesOverviewAndArchivedFlag() async throws {
        let e = try ShellEnv()
        await e.loaded()
        let d = try #require(e.model.projectViewData)
        #expect(d.overview.project.id == "p1" && !d.isArchived)
        try e.store.archiveProject(id: "p2", now: e.t0 + 1)
        e.model.viewArchived("p2")
        let a = try #require(e.model.projectViewData)
        #expect(a.isArchived && a.overview.project.id == "p2")
    }

    // MARK: new project command
    @Test func newProjectCommandOpensSheetOnce() throws {
        let e = try ShellEnv()
        #expect(e.model.newProjectSheet == nil)
        e.model.newProject()
        let first = try #require(e.model.newProjectSheet)
        #expect(e.model.lastCommand == "newProject")
        e.model.newProject()                      // while open: no-op, same sheet
        #expect(e.model.newProjectSheet === first)
    }

    @Test func commandNOpensSheetFromMenuAndSidebar() throws {
        let e = try ShellEnv()
        e.model.newProject()                      // ShellCommands and the sidebar button both call this
        #expect(e.model.newProjectSheet != nil)
        e.model.newProjectSheet = nil
        e.model.newProject()
        #expect(e.model.newProjectSheet != nil)
    }

    @Test func sheetPreselectsShownProjectsRepo() throws {
        let e = try ShellEnv()
        e.model.select(projectID: "p3")
        e.model.newProject()
        #expect(e.model.newProjectSheet?.repo?.path == "/code/web")
    }

    // MARK: archive
    @Test func archiveWithOpenSessionsNeedsConfirmationThenClosesTerminals() async throws {
        let e = try ShellEnv()
        let id = try #require(e.manager.newSession(projectId: "p1", agent: .other))
        try e.store.recordEvent(sessionId: id, kind: "working", payloadJSON: nil, at: e.t0 + 500)   // it got a prompt: archive ENDS it
        #expect(e.manager.running.contains(id))
        e.model.archiveShownProject(confirmed: false)
        #expect(e.model.archiveConfirm == ArchiveConfirm(projectID: "p1", name: "One", openCount: 1))
        #expect(try e.project("p1").status == .live && e.manager.running.contains(id))   // nothing happened yet
        e.model.archiveShownProject(confirmed: true)
        #expect(e.model.archiveConfirm == nil)
        #expect(try e.project("p1").status == .archived)
        #expect(e.backend.released.contains(id) && e.manager.running.isEmpty)
        #expect(try e.store.session(id: id)?.endedAt != nil)
    }

    /// Empty sessions are deleted on close, so archiving a project whose only open session never got a prompt leaves no row behind.
    @Test func archiveDeletesEmptyOpenSessionsAndEndsPromptedOnes() throws {
        let e = try ShellEnv()
        let empty = try #require(e.manager.newSession(projectId: "p1", agent: .other))
        try e.store.recordEvent(sessionId: empty, kind: "sessionStarted", payloadJSON: nil, at: e.t0 + 500)   // hooks worked, no prompt
        let prompted = try #require(e.manager.newSession(projectId: "p1", agent: .other))
        try e.store.recordEvent(sessionId: prompted, kind: "working", payloadJSON: nil, at: e.t0 + 500)
        e.model.archiveShownProject(confirmed: false)
        #expect(e.model.archiveConfirm?.openCount == 2)
        e.model.archiveShownProject(confirmed: true)
        #expect(try e.project("p1").status == .archived)
        #expect(e.manager.running.isEmpty && e.backend.released.contains(empty) && e.backend.released.contains(prompted))
        #expect(try e.store.session(id: empty) == nil)
        #expect(try e.store.session(id: prompted)?.endedAt != nil)
    }

    @Test func archiveWithoutOpenSessionsDoesNotAsk() throws {
        let e = try ShellEnv()
        e.model.archiveShownProject(confirmed: false)
        #expect(e.model.archiveConfirm == nil)
        #expect(try e.project("p1").status == .archived)
    }

    @Test func archiveKeepsWorktreeAndBranch() throws {
        let e = try ShellEnv()
        e.model.archiveShownProject(confirmed: false)
        let p = try e.project("p1")
        #expect(p.branch == "b1" && p.worktreePath == "/code/pay-b1")
        #expect(!e.git.calls.contains { $0.hasPrefix("remove") })
    }

    @Test func archiveSelectsNextLiveProjectInSameRepoFirst() throws {
        let e = try ShellEnv()
        e.model.archiveShownProject(confirmed: false)
        #expect(e.model.selectedProjectID == "p2")        // same repo r1, not p3
        #expect(e.model.snapshot.groups.first { $0.id == "r1" }?.archivedCount == 1)   // Archive count
        #expect(!e.model.snapshot.groups.flatMap(\.live).contains { $0.id == "p1" })
    }

    @Test func archivingLastProjectClearsSelection() throws {
        let e = try ShellEnv()
        e.model.archiveShownProject(confirmed: false)     // -> p2
        e.model.archiveShownProject(confirmed: false)     // -> p3 (other repo)
        #expect(e.model.selectedProjectID == "p3")
        e.model.archiveShownProject(confirmed: false)
        #expect(e.model.selectedProjectID == nil && e.model.shownProject == nil && e.model.overview == nil)
        // the repo group stays so the Archive row is reachable
        #expect(e.model.snapshot.groups.first { $0.id == "r2" }?.archivedCount == 1)
    }

    @Test func archivedViewIsNotArchivableAgain() throws {
        let e = try ShellEnv()
        try e.store.archiveProject(id: "p2", now: e.t0 + 1)
        e.model.viewArchived("p2")
        e.model.archiveShownProject(confirmed: true)
        let (p2, p1) = (try e.project("p2"), try e.project("p1"))
        #expect(p2.status == .archived && p1.status == .live)
    }

    // MARK: viewing archived
    @Test func viewedArchivedClearedOnSelectProject() throws {
        let e = try ShellEnv()
        try e.store.archiveProject(id: "p2", now: e.t0 + 1)
        e.model.refresh()
        e.model.viewArchived("p2")
        #expect(e.model.viewedArchivedID == "p2" && e.model.shownProject?.project.id == "p2" && e.model.selectedTab == .project)
        e.model.select(projectID: "p3")
        #expect(e.model.viewedArchivedID == nil && e.model.shownProject?.project.id == "p3")
    }

    @Test func archivedViewShowsNoSessionTabsAndStartsNothing() throws {
        let e = try ShellEnv()
        try e.addSession("old", project: "p2", start: e.t0, end: e.t0 + 60)
        try e.store.archiveProject(id: "p2", now: e.t0 + 1)
        e.model.viewArchived("p2")
        #expect(e.model.selectedTab == .project)
        e.model.startSession(agent: .other)
        e.model.openSession("old")
        #expect(try e.store.openSessions(projectId: "p2").isEmpty && e.backend.started.isEmpty)
        #expect(e.model.selectedTab == .project)
    }

    // MARK: resume project
    @Test func resumeProjectUnarchivesSelectsAndReopensLast() async throws {
        let e = try ShellEnv()
        try e.addSession("old", project: "p2", start: e.t0 + 1, end: e.t0 + 120)
        try e.addSession("older", project: "p2", start: e.t0, end: e.t0 + 50)
        try e.store.archiveProject(id: "p2", now: e.t0 + 1)
        e.model.refresh(); e.model.viewArchived("p2")
        await e.model.resumeProject(id: "p2")
        #expect(try e.project("p2").status == .live)
        #expect(e.model.viewedArchivedID == nil && e.model.selectedProjectID == "p2")
        #expect(e.backend.started == ["old"])                         // the most recently ended top-level session
        #expect(e.model.selectedTab == .session("old"))
        #expect(try e.project("p2").lastActiveAt > e.t0 + 20)       // last_active_at bumped
    }

    @Test func resumeProjectWithoutSessionsStaysOnProjectTab() async throws {
        let e = try ShellEnv()
        try e.store.archiveProject(id: "p2", now: e.t0 + 1)
        await e.model.resumeProject(id: "p2")
        #expect(try e.project("p2").status == .live && e.model.selectedProjectID == "p2")
        #expect(e.backend.started.isEmpty && e.model.selectedTab == .project)
    }

    @Test func resumeProjectWithMissingWorktreeSelectsButStartsNothing() async throws {
        let e = try ShellEnv()
        try e.addSession("old", project: "p2", start: e.t0, end: e.t0 + 60)
        try e.store.archiveProject(id: "p2", now: e.t0 + 1)
        e.setHealth(.worktreeMissing, project: "p2")
        await e.model.resumeProject(id: "p2")
        #expect(try e.project("p2").status == .live && e.model.selectedProjectID == "p2")
        #expect(e.backend.started.isEmpty)
        #expect(e.model.inspection?.status.health == .worktreeMissing)
    }

    // MARK: resume last / open session
    @Test func resumeLastNoOpWithoutSessions() throws {
        let e = try ShellEnv()
        e.model.resumeLast()
        #expect(e.backend.started.isEmpty && e.model.selectedTab == .project)
    }

    @Test func resumeLastClosedSessionRelaunchesViaManager() throws {
        let e = try ShellEnv()
        try e.addSession("c1", start: e.t0, end: e.t0 + 60)
        e.model.refresh()
        #expect(e.model.overview?.resumeTargetId == "c1")
        e.model.resumeLast()
        #expect(e.backend.started == ["c1"] && e.model.selectedTab == .session("c1"))
        #expect(try e.store.session(id: "c1")?.endedAt == nil)
    }

    @Test func resumeLastOpenSessionSelectsItsTabWithoutRelaunch() throws {
        let e = try ShellEnv()
        let id = try #require(e.manager.newSession(projectId: "p1", agent: .other))
        e.model.refresh()
        e.model.select(tab: .project)
        let launches = e.backend.started.count
        e.model.resumeLast()
        #expect(e.model.selectedTab == .session(id) && e.backend.started.count == launches)
    }

    @Test func openSessionSelectsOpenTabOrResumes() throws {
        let e = try ShellEnv()
        let open = try #require(e.manager.newSession(projectId: "p1", agent: .other))
        try e.addSession("closed", start: e.t0, end: e.t0 + 60)
        e.model.refresh(); e.model.select(tab: .project)
        let n = e.backend.started.count
        e.model.openSession(open)
        #expect(e.model.selectedTab == .session(open) && e.backend.started.count == n)
        e.model.openSession("closed")
        #expect(e.model.selectedTab == .session("closed") && e.backend.started.last == "closed")
    }

    // MARK: health
    @Test func newSessionBlockedWhenWorktreeMissingSelectsProjectTab() async throws {
        let e = try ShellEnv()
        e.setHealth(.worktreeMissing)
        e.model.select(projectID: "p2"); e.model.select(projectID: "p1")
        await e.until { e.model.inspection?.status.health == .worktreeMissing }
        #expect(e.model.unsafeToStartSessions)
        e.model.select(tab: .project)
        e.model.startSession(agent: .other)
        #expect(try e.store.openSessions(projectId: "p1").isEmpty && e.backend.started.isEmpty)
        #expect(e.model.selectedTab == .project)
    }

    @Test func healthyProjectStartsSessionInWorktree() async throws {
        let e = try ShellEnv()
        await e.loaded()
        #expect(!e.model.unsafeToStartSessions)
        e.model.startSession(agent: .other)
        let s = try #require(try e.store.openSessions(projectId: "p1").first)
        #expect(s.cwd == "/code/pay-b1" && e.model.selectedTab == .session(s.id))
    }

    @Test func recreateWorktreeRestoresAndClearsBanner() async throws {
        let e = try ShellEnv()
        e.setHealth(.worktreeMissing)
        e.model.loadInspection()
        await e.until { e.model.inspection?.status.health == .worktreeMissing }
        await e.model.recreateWorktree()
        #expect(e.git.calls.contains("restore b1 /code/pay-b1"))
        #expect(e.model.inspection?.status.health == .ok && e.model.projectError == nil)
        #expect(!e.model.unsafeToStartSessions)
    }

    @Test func recreateFromMissingBranchCreatesFromDefault() async throws {
        let e = try ShellEnv()
        e.setHealth(.branchMissing)
        e.git.branches["/code/pay"] = ["main", "b2"]   // b1 is gone
        e.model.loadInspection()
        await e.until { e.model.inspection?.status.health == .branchMissing && e.model.projectViewData?.defaultBranch != nil }
        #expect(e.model.projectViewData?.defaultBranch == "main")
        await e.model.recreateWorktree()
        #expect(e.git.calls.contains { $0.hasPrefix("create b1 /code/pay-b1") })
    }

    @Test func recreateFailureShowsTypedErrorInBanner() async throws {
        let e = try ShellEnv()
        e.setHealth(.worktreeMissing)
        e.model.loadInspection()
        await e.until { e.model.inspection?.status.health == .worktreeMissing }
        e.git.failNext = .gitFailed(stderr: "fatal: boom\nmore detail")
        await e.model.recreateWorktree()
        #expect(e.model.projectError == "Git failed: fatal: boom")
        #expect(e.model.projectViewData?.error == "Git failed: fatal: boom")
        #expect(e.model.inspection?.status.health == .worktreeMissing)
    }

    @Test func locateRepositoryRelocatesThroughPicker() async throws {
        let e = try ShellEnv()
        e.setHealth(.repoMissing)
        e.model.loadInspection()
        await e.until { e.model.inspection?.status.health == .repoMissing }
        e.git.repos["/code/pay-moved"] = RepoInfo(path: "/code/pay-moved", name: "pay-moved", currentBranch: "main", defaultBranch: "main")
        e.picker.url = URL(fileURLWithPath: "/code/pay-moved")
        await e.model.locateRepo()
        #expect(e.picker.messages.count == 1)
        #expect(try e.store.repo(path: "/code/pay-moved")?.id == "r1")
        #expect(e.model.projectError == nil)
    }

    @Test func locateRepositoryCancelledOrNotARepoChangesNothing() async throws {
        let e = try ShellEnv()
        e.picker.url = nil
        await e.model.locateRepo()
        #expect(try e.store.repo(path: "/code/pay")?.id == "r1")
        e.picker.url = URL(fileURLWithPath: "/not/a/repo")
        await e.model.locateRepo()
        #expect(try e.store.repo(path: "/code/pay")?.id == "r1")
        #expect(e.model.projectError == "/not/a/repo isn't inside a Git repository.")
    }

    @Test func locateRepositoryOntoAnotherReposFolderIsRejected() async throws {
        let e = try ShellEnv()
        e.picker.url = URL(fileURLWithPath: "/code/web")   // owned by r2
        await e.model.locateRepo()
        #expect(try e.store.repo(path: "/code/pay")?.id == "r1")
        #expect(e.model.projectError != nil)
    }

    @Test func bannerCopyIsExactPerHealth() throws {
        let e = try ShellEnv()
        let p = try e.project("p1"), r = try #require(try e.store.repo(id: "r1"))
        func b(_ h: WorktreeHealth, d: String? = "main") -> ProjectFormat.Banner? { ProjectFormat.banner(h, project: p, repo: r, defaultBranch: d) }
        #expect(b(.ok) == nil)
        #expect(b(.repoMissing) == .init(title: "Repository not found", body: "/code/pay isn't there anymore. It may have been moved or renamed.", action: "Locate repository…"))
        #expect(b(.notAGitRepo) == .init(title: "Not a Git repository", body: "/code/pay exists but is no longer a Git repository.", action: "Locate repository…"))
        #expect(b(.worktreeMissing) == .init(title: "Worktree folder is missing", body: "/code/pay-b1 was moved or deleted. Branch b1 is still in pay.", action: "Recreate worktree"))
        #expect(b(.branchMissing) == .init(title: "Branch and worktree are gone", body: "b1 no longer exists in pay, and neither does /code/pay-b1.", action: "Recreate from main"))
    }

    // MARK: docs / reader
    @Test func openDocRecordsReaderPathAndOpensReader() throws {
        let e = try ShellEnv()
        e.model.select(tab: .project)
        #expect(!e.model.readerVisible && e.model.activeReaderModel?.tabs.isEmpty != false)
        e.model.readerServices.probe = FakeFileProbe(files: ["/code/pay-b1/PLAN.md": .regular])   // M6: a doc link opens a reader tab (existing regular files only)
        e.model.openDoc(DocLink(kind: .plan, label: "PLAN.md", path: "/code/pay-b1/PLAN.md"))
        #expect(e.model.activeReaderModel?.activeTab?.path == "/code/pay-b1/PLAN.md" && e.model.readerVisible)
    }

    @Test func projectTabReaderStillCollapsedByDefault() throws {
        let e = try ShellEnv()
        e.model.select(tab: .project)
        #expect(!e.model.readerVisible)
    }

    // MARK: per-project dock
    @Test func dockShellsAreScopedPerProject() throws {
        let e = try ShellEnv()
        let a = e.model.centerActions
        e.model.select(projectID: "p1")
        _ = a.dockTerminal("1", e.model.selectedCwd)
        e.model.select(projectID: "p3")
        _ = e.model.centerActions.dockTerminal("1", e.model.selectedCwd)
        #expect(e.backend.shells.map(\.id) == ["dock:p1:1", "dock:p3:1"])
        #expect(e.backend.shells.map(\.cwd) == ["/code/pay-b1", "/code/web-b3"])
        e.model.select(projectID: "p1")
        _ = e.model.centerActions.dockTerminal("1", e.model.selectedCwd)
        #expect(e.backend.shells.last?.id == "dock:p1:1")   // switching back reuses p1's shell id, not p3's
    }

    @Test func sessionTabsFollowSelectedProject() throws {
        let e = try ShellEnv()
        let s1 = try #require(e.manager.newSession(projectId: "p1", agent: .other))
        let s3 = try #require(e.manager.newSession(projectId: "p3", agent: .other))
        e.model.select(projectID: "p3"); e.model.select(projectID: "p1")
        #expect(e.model.center.tabs.contains(.session(s1)) && !e.model.center.tabs.contains(.session(s3)))
        e.model.select(projectID: "p3")
        #expect(e.model.center.tabs.contains(.session(s3)) && !e.model.center.tabs.contains(.session(s1)))
        #expect(e.manager.running == [s1, s3])   // the hidden project's terminal keeps running
    }

    // MARK: ProjectActions wiring
    @Test func projectActionsDriveTheModel() async throws {
        let e = try ShellEnv()
        let a = e.model.projectActions
        a.onAddTodo("From project view")
        #expect(try e.store.todos(projectId: "p1").map(\.text) == ["From project view"])
        a.onRename("Renamed")
        #expect(try e.project("p1").name == "Renamed")
        a.onArchive()
        #expect(try e.project("p1").status == .archived)
    }
}
