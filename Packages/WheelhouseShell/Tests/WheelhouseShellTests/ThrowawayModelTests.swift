import Testing
import Foundation
import GRDB
@testable import WheelhouseCore
import WheelhouseAgents
@testable import WheelhouseShell

// docs/contracts/mt.md section 3 + T6/T7/T9: picker and start flow, selection rules, move. Real ShellModel, fake git, in-memory store.

@MainActor @Suite struct ThrowawayModelTests {
    // MARK: picker / start
    @Test func openPickerFlagsRepoAndWritesNothing() throws {
        let e = try ShellEnv()
        e.model.openThrowawayPicker()
        #expect(e.model.agentPickerOpen && e.model.agentPickerThrowawayRepoID == "r1" && e.model.pickerThrowawayRepoID == "r1")
        e.model.agentPickerOpen = false
        #expect(e.model.agentPickerThrowawayRepoID == nil, "reset when the picker closes")
        e.model.openThrowawayPicker(repoID: "r2")
        #expect(e.model.pickerThrowawayRepoID == "r2")
        #expect(try e.rowCount() == 0)
        #expect(e.allSessionCount == 0)
    }

    @Test func cancelledPickerLeavesNoRow() async throws {
        let e = try ShellEnv()
        let before = e.model.snapshot
        e.model.openThrowawayPicker()
        e.model.agentPickerOpen = false
        try await Task.sleep(for: .milliseconds(100))
        e.model.refresh()
        #expect(try e.rowCount() == 0)
        #expect(e.model.snapshot == before && e.backend.started.isEmpty)
    }

    @Test func chooseEnsuresSelectsAndStarts() async throws {
        let e = try ShellEnv(); e.detectAgents()
        e.model.select(projectID: "p3")   // a different repo is selected: the picker target (r1) wins over the selection
        e.model.openThrowawayPicker(repoID: "r1")
        e.model.chooseAgent(.claude, bypass: false)
        #expect(!e.model.agentPickerOpen)
        #expect(await eventually { e.manager.sessions.count == 1 })
        let s = try #require(e.manager.sessions.values.first)
        #expect(s.projectId == twID && s.cwd == "/code/pay" && e.model.selectedProjectID == twID)
        #expect(try e.rowCount() == 1 && e.store.project(id: twID)?.status == .live)
        #expect(e.model.center.selected == .session(s.id) && e.backend.started == [s.id])
        #expect(e.model.snapshot.groups.first { $0.id == "r1" }?.live.first?.id == twID, "first under its repo")
        // idempotent: a second start reuses the row
        e.model.openThrowawayPicker(); e.model.chooseAgent(.claude, bypass: false)
        #expect(await eventually { e.manager.sessions.count == 2 })
        #expect(try e.rowCount() == 1)
    }

    @Test func ensureFailureSetsProjectErrorNoSession() async throws {
        let e = try ShellEnv(); e.detectAgents()
        e.git.repos["/code/pay"] = nil   // inspectRepo -> notAGitRepo
        e.model.openThrowawayPicker(); e.model.chooseAgent(.claude, bypass: false)
        #expect(await eventually { e.model.projectError != nil })
        #expect(e.model.projectError == GitWorktreeError.notAGitRepo(path: "/code/pay").message)
        #expect(e.allSessionCount == 0 && e.backend.started.isEmpty)
        #expect(try e.rowCount() == 0)
    }

    @Test func pickerWorksWhileArchivedViewed() async throws {
        let e = try ShellEnv(); e.detectAgents()
        try e.store.archiveProject(id: "p1", now: e.t0 + 80)
        e.model.refresh(); e.model.viewArchived("p1")
        #expect(e.model.viewedArchivedID == "p1" && e.model.throwawayContextRepo?.id == "r1")
        e.model.openAgentPicker(); #expect(!e.model.agentPickerOpen, "the normal picker still refuses an archived view")
        e.model.openThrowawayPicker()
        #expect(e.model.agentPickerOpen && e.model.agentPickerThrowawayRepoID == "r1")
        e.model.chooseAgent(.claude, bypass: false)
        #expect(await eventually { e.manager.sessions.count == 1 })
        #expect(e.manager.sessions.values.first?.projectId == twID && e.model.selectedProjectID == twID)
    }

    @Test func commandTInThrowawayStartsThrowawaySession() async throws {
        let e = try ShellEnv(); e.detectAgents()
        try e.makeThrowaway(); e.model.select(projectID: twID)
        e.model.perform(.newSession)
        #expect(e.model.agentPickerOpen && e.model.pickerThrowawayRepoID == "r1")
        e.model.chooseAgent(.claude, bypass: false)
        #expect(await eventually { e.manager.sessions.count == 1 })
        #expect(e.manager.sessions.values.first?.projectId == twID)
        #expect(try e.rowCount() == 1)
    }

    // MARK: T7
    @Test func defaultSelectionSkipsThrowaway() throws {
        let e = try ShellEnv(); try e.makeThrowaway()
        try e.store.db.write { try $0.execute(sql: "UPDATE projects SET last_active_at = ? WHERE id = ?", arguments: [e.t0 + 99_999, twID]) }
        let snap = try e.store.sidebarSnapshot(now: e.t0 + 100_000)
        #expect(snap.groups.flatMap(\.live).contains { $0.id == twID })
        let d = UserDefaults(suiteName: "wheelhouse.tw.\(UUID().uuidString)") ?? .standard
        let m = ShellModel(defaults: d, snapshot: snap)
        #expect(m.selectedProjectID != nil && m.selectedProjectID != twID && m.selectedProjectID == snap.firstSelectableProjectID)
        m.selectedProjectID = nil; m.apply(snap)
        #expect(m.selectedProjectID == snap.firstSelectableProjectID && m.selectedProjectID != twID, "apply(_:) uses the same rule")
    }

    @Test func neighborSkipsThrowaway() throws {
        let e = try ShellEnv(); try e.makeThrowaway()   // r1 rows: throwaway, p1, p2
        e.model.select(projectID: "p1")
        e.model.archiveProject(id: "p1")
        #expect(e.model.selectedProjectID == "p2", "the next real project, never the throwaway")
        e.model.archiveProject(id: "p2")
        #expect(e.model.selectedProjectID == "p3", "no real project left in the repo: first live one elsewhere")
        #expect(try e.store.project(id: twID)?.status == .live)
    }

    @Test func cannotBeArchivedByAnyRoute() async throws {
        let e = try ShellEnv(); try e.makeThrowaway(); e.model.select(projectID: twID)
        let id = try #require(e.manager.newSession(projectId: twID, agent: .other)); e.model.refresh()
        e.model.perform(.archiveProject)                       // ⌃⌘A
        e.model.archiveSelectedProject()
        e.model.archiveProject(id: twID)                       // header, overflow, context menu, bar
        e.model.archiveShownProject(confirmed: false); e.model.archiveShownProject(confirmed: true)
        e.model.runCommandBar(.archiveProject(twID))
        #expect(e.model.archiveConfirm == nil && e.model.selectedProjectID == twID)
        #expect(try e.store.project(id: twID)?.status == .live && e.manager.sessions[id] != nil, "its sessions stay open")
        // the menu item is disabled for it (SwiftUI Commands cannot be introspected: structural check, as for the other shortcuts)
        let src = SourceFiles.text("ShellCommands.swift")
        #expect(src.contains("case .archiveProject:") && src.contains("isThrowaway"))
    }

    @Test func todoPickerExcludesThrowaway() throws {
        let e = try ShellEnv(); try e.makeThrowaway()
        let projects = e.model.todoPickerGroups.flatMap(\.projects).map(\.id)
        #expect(!projects.contains(twID) && projects.contains("p1") && projects.contains("p3"))
    }

    @Test func todosNeverLinkToThrowaway() throws {
        let e = try ShellEnv(); try e.makeThrowaway(); e.model.select(projectID: twID)
        e.model.addTodo(text: "from the throwaway view", linkToShown: true)
        e.model.addTodo(text: "explicit", projectID: twID)
        let t = try #require(e.model.snapshot.todos.first)
        e.model.setTodoProject(t.id, projectID: twID)
        e.model.linkTodoToShown(t.id, true)
        e.model.refresh()
        #expect(e.model.snapshot.todos.count == 2 && e.model.snapshot.todos.allSatisfy { $0.projectId != twID }, "stored as NULL by the store")
    }

    @Test func newProjectMainPathShowsMainWorktreeCopy() async throws {
        let e = try ShellEnv()
        e.model.newProject()
        let s = try #require(e.model.newProjectSheet)
        _ = await s.advance(); s.name = "Thing"; _ = await s.advance()
        s.worktreePath = "/code/pay"   // the repo's own path
        await s.refreshPreflight()
        #expect(s.conflicts.contains(.mainWorktree(path: "/code/pay")) && !s.conflicts.contains(.pathExists("/code/pay")) && !s.canAdvance)
        #expect(s.conflicts.first?.message == "/code/pay is the repository's main checkout. Wheelhouse never removes or replaces it.")
    }

    @Test func newErrorsHaveExactCopy() {
        #expect(ShellModel.message(ProjectError.reserved) == "The main checkout can't be archived, renamed or removed from Wheelhouse.")
        #expect(ShellModel.message(ProjectError.notMainCheckout(path: "/w")) == "/w is a linked worktree, not the repository's main checkout.")
        #expect(ShellModel.message(GitWorktreeError.mainWorktree(path: "/w")) == "/w is the repository's main checkout. Wheelhouse never removes or replaces it.")
        for m in [MoveSessionError.notInThrowaway, .notTopLevel, .wrongRepo, .targetNotLive, .targetIsThrowaway] {
            #expect(!ShellModel.message(m).isEmpty && !ShellModel.message(m).contains("MoveSessionError"), "\(m) is mapped")
        }
    }

    @Test func throwawayInspectionSkipsPullRequestSource() async throws {
        let e = try ShellEnv(); try e.makeThrowaway()
        let src = CountingPRSource(); e.model.attach(store: e.store, git: e.git, pullRequests: src, folderPicker: e.picker)
        e.model.attach(manager: e.manager)
        e.model.select(projectID: twID)
        #expect(await eventually { e.model.inspection != nil && e.model.pullRequests != nil })
        #expect(src.calls == 0 && e.model.inspection?.docs.isEmpty == true && e.git.calls.isEmpty, "no gh query, no docs, no git mutation")
        e.model.select(projectID: "p1")
        #expect(await eventually { src.calls == 1 }, "the counting source is live for real projects")
    }

    // MARK: T6
    @Test func dirtyNeverBlocksStart() async throws {
        let e = try ShellEnv(); e.detectAgents()
        e.git.statuses["/code/pay"] = WorktreeStatus(health: .ok, branch: "feature/x", isDirty: true)
        e.model.openThrowawayPicker()
        #expect(await eventually { e.model.throwawayCheckout != nil })
        #expect(e.model.throwawayCheckout?.status.isDirty == true && !e.model.unsafeToStartSessions)
        e.model.chooseAgent(.claude, bypass: false)
        #expect(await eventually { e.manager.sessions.count == 1 }, "a chip, never a block")
    }

    @Test func checkoutLoadedOnPickerOpenAndSelect() async throws {
        let e = try ShellEnv()
        let st = WorktreeStatus(health: .ok, branch: "main", isDirty: true)
        e.git.statuses["/code/pay"] = st
        e.model.openThrowawayPicker()
        #expect(await eventually { e.model.throwawayCheckout != nil })
        #expect(e.model.throwawayCheckout == ThrowawayCheckout(repoID: "r1", path: "/code/pay", status: st))
        e.model.agentPickerOpen = false
        // selecting the throwaway loads it as well
        try e.makeThrowaway(); await e.settle(); await e.selectStably("p3"); e.model.throwawayCheckout = nil
        e.git.statuses["/code/pay"] = WorktreeStatus(health: .ok, branch: "dev")
        e.model.select(projectID: twID)
        #expect(await eventually { e.model.throwawayCheckout?.status.branch == "dev" })
        #expect(e.model.throwawayCheckout?.repoID == "r1" && e.model.throwawayCheckout?.status.isDirty == false)
    }

    // MARK: T9
    @Test func moveReparentsAndTabLeaves() throws {
        let e = try ShellEnv(); try e.makeThrowaway(); e.model.select(projectID: twID)
        let id = try e.runSession(project: twID)
        #expect(e.model.center.tabs.contains(.session(id)))
        e.model.requestMove(sessionID: id)
        let req = try #require(e.model.movePicker)
        #expect(req.id == id && req.repoName == "pay" && req.repoPath == "/code/pay" && req.title == e.manager.sessions[id]?.title)
        e.model.move(sessionID: id, toProject: "p1")
        #expect(try e.store.session(id: id)?.projectId == "p1" && e.store.session(id: id)?.cwd == "/code/pay", "cwd kept")
        #expect(e.manager.running.contains(id) && e.backend.released.isEmpty, "the terminal keeps running")
        #expect(!e.model.center.tabs.contains(.session(id)), "the tab leaves the throwaway view")
        #expect(e.manager.tabs(for: "p1").contains { $0.id == id } && e.manager.tabs(for: twID).isEmpty)
        e.model.select(projectID: "p1")
        #expect(e.model.center.tabs.contains(.session(id)))
        #expect(e.model.projectError == nil)
    }

    @Test func moveOnlyForThrowawaySessions() throws {
        let e = try ShellEnv(); try e.makeThrowaway()
        let real = try e.runSession(project: "p1")
        e.model.requestMove(sessionID: real)
        #expect(e.model.movePicker == nil)
        e.model.move(sessionID: real, toProject: "p2")
        #expect(try e.store.session(id: real)?.projectId == "p1" && e.model.projectError != nil)
        // other repo: refused with the store's error, nothing moves
        e.model.projectError = nil
        let tw = try #require(e.manager.newSession(projectId: twID, agent: .other)); e.model.refresh()
        e.model.move(sessionID: tw, toProject: "p3")
        #expect(try e.store.session(id: tw)?.projectId == twID && e.model.projectError == ShellModel.message(MoveSessionError.wrongRepo))
    }

    @Test func modalOpenCoversMovePicker() throws {
        let e = try ShellEnv()
        #expect(!e.model.modalOpen)
        e.model.movePicker = MoveSessionRequest(id: "s1", title: "T", repoName: "pay", repoPath: "/code/pay")
        #expect(e.model.modalOpen && e.model.keyContext == .sheet)
        e.model.movePicker = nil
        #expect(!e.model.modalOpen)
    }

    @Test func staleSnapshotWithoutTheThrowawayKeepsTheSelection() throws {
        let e = try ShellEnv()
        let stale = e.model.snapshot                     // taken before the throwaway row existed
        try e.makeThrowaway(); e.model.select(projectID: twID)
        e.model.apply(stale)
        #expect(e.model.selectedProjectID == twID, "a throwaway row is never deleted, so a snapshot without it is stale")
    }
}

final class CountingPRSource: PullRequestSource, @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    var calls: Int { lock.lock(); defer { lock.unlock() }; return n }
    func hit() { lock.lock(); n += 1; lock.unlock() }
    func pullRequests(repoPath: String, branch: String) async -> PullRequestResult { hit(); return .list([]) }

}
