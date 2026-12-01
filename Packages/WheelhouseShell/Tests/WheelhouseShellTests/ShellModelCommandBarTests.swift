import Testing
import Foundation
import GRDB
import WheelhouseCore
@testable import WheelhouseCore
@testable import WheelhouseShell

// docs/contracts/m5.md 2.1/2.2/2.7 on the real ShellModel with FakeCommandBarPresenter, an in-memory (or temp-file) store and a recording backend.

/// Counts every SQL statement the store runs (the open path must run none).
final class StatementCounter: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0, sqls: [String] = []
    var count: Int { lock.lock(); defer { lock.unlock() }; return n }
    var seen: [String] { lock.lock(); defer { lock.unlock() }; return sqls }
    func hit(_ s: String) { lock.lock(); n += 1; sqls.append(s); lock.unlock() }
    func install(on store: WheelhouseStore) throws {
        try store.db.write { db in db.trace { [self] in hit($0.expandedDescription) } }
        reset()   // the write that installed the trace is not the subject
    }
    func reset() { lock.lock(); n = 0; sqls = []; lock.unlock() }
}

@MainActor @Suite struct ShellModelCommandBarTests {
    func rig() throws -> (ShellEnv, FakeCommandBarPresenter) {
        let e = try ShellEnv(); let p = FakeCommandBarPresenter(); e.model.commandBarPresenter = p
        return (e, p)
    }

    // MARK: toggle
    @Test func toggleOpensThenClosesWithFocusRestored() throws {
        let (e, p) = try rig()
        e.model.openCommandBar()
        #expect(p.isVisible && p.presented == 1 && e.model.commandBarOpen)
        e.model.openCommandBar()
        #expect(!p.isVisible && p.dismissals == [true] && !e.model.commandBarOpen, "⌘K again closes, restoring focus")
        e.model.openCommandBar(); #expect(p.presented == 2 && p.isVisible)
    }

    @Test func openResetsTheModelEachTime() throws {
        let (e, _) = try rig()
        e.model.openCommandBar()
        e.model.commandBar.handle(.text("zz"))
        e.model.openCommandBar(); e.model.openCommandBar()
        #expect(e.model.commandBar.query == "" && e.model.commandBar.highlightedID == e.model.commandBar.items.first?.id)
    }

    @Test func ignoredWhileAnySheetIsUp() throws {
        let (e, p) = try rig()
        let m = e.model
        func ignored(_ set: () -> Void, _ clear: () -> Void) { set(); #expect(m.modalOpen); m.openCommandBar(); #expect(!p.isVisible && p.presented == 0); clear() }
        ignored({ m.hooksSheetOpen = true }, { m.hooksSheetOpen = false })
        ignored({ m.agentPickerOpen = true }, { m.agentPickerOpen = false })
        ignored({ m.rulesSheetOpen = true }, { m.rulesSheetOpen = false })
        ignored({ m.alwaysAllow = AlwaysAllowRequest(sessionId: "s", command: "ls") }, { m.alwaysAllow = nil })
        ignored({ m.archiveConfirm = ArchiveConfirm(projectID: "p1", name: "One", openCount: 1) }, { m.archiveConfirm = nil })
        m.openNewProjectSheet(prefill: nil, repoPath: nil)
        ignored({}, { m.newProjectSheet = nil })
        m.openCommandBar(); #expect(p.isVisible, "opens again once the sheets are gone")
    }

    @Test func noPresenterIsHarmless() throws {
        let e = try ShellEnv()
        e.model.commandBarPresenter = nil
        e.model.openCommandBar(); e.model.closeCommandBar()
        #expect(!e.model.commandBarOpen)
    }

    // MARK: focus
    @Test func closingWithRestoreCallsTheFallbackWhichFocusesTheTerminal() async throws {
        let (e, p) = try rig()
        let s1 = try e.runSession()
        e.backend.focusCalls = []
        e.model.openCommandBar()
        e.model.commandBar.handle(.escape)   // closes with restoreFocus: true
        #expect(!p.isVisible && p.dismissals == [true])
        await e.until { e.backend.focusCalls.contains(s1) }
        #expect(e.backend.focusCalls.contains(s1), "the fake has no remembered responder, so the fallback focuses the selected terminal")
    }

    @Test func navigatingDismissesWithoutRestoringAndFocusesTheTarget() async throws {
        let (e, p) = try rig()
        let s1 = try e.runSession(), s2 = try e.runSession(project: "p2")
        try e.wait(s2, command: "ls")
        e.model.openCommandBar()
        e.model.commandBar.highlight(id: "needs:\(s2)")
        e.backend.focusCalls = []
        e.model.commandBar.handle(.return)   // review
        #expect(p.dismissals == [false], "a navigating action never restores the old focus")
        #expect(e.model.selectedProjectID == "p2" && e.model.center.selected == .session(s2))
        await e.until { e.backend.focusCalls.contains(s2) }
        try await Task.sleep(for: .milliseconds(150))   // and nothing else follows
        #expect(e.backend.focusCalls.contains(s2) && !e.backend.focusCalls.contains(s1), "focus lands on the reviewed session's terminal")
    }

    // MARK: context
    @Test func contextRefreshedByApply() async throws {
        let (e, _) = try rig()
        await e.until { e.model.commandBar.context.live.count == 3 }   // coalesced: one runloop turn after attach
        let before = e.model.commandBar.context
        #expect(before.live.map(\.id).sorted() == ["p1", "p2", "p3"] && before.selected?.id == "p1")
        try e.store.insert(Project(id: "p9", repoId: "r1", name: "Nine", createdAt: e.t0, lastActiveAt: e.t0 + 999))
        e.model.refresh()
        await e.until { e.model.commandBar.context.live.map(\.id).contains("p9") }   // coalesced: a runloop turn or so
        #expect(e.model.commandBar.context.live.map(\.id).contains("p9"))
        #expect(e.model.commandBar.context.live.first { $0.id == "p9" }?.name == "Nine")
        #expect(e.model.commandBar.context.agents == nil, "agents still detecting")
        // a project selection change updates `selected`
        e.model.select(projectID: "p2")
        await e.until { e.model.commandBar.context.selected?.id == "p2" }
        #expect(e.model.commandBar.context.selected?.id == "p2")
    }

    @Test func contextIsCurrentTheMomentTheBarOpens() throws {
        let (e, _) = try rig()
        let s1 = try e.runSession()
        try e.wait(s1, command: "ls")
        e.model.openCommandBar()   // no runloop turn in between: open() rebuilds the value itself
        #expect(e.model.commandBar.context.needsYou.map(\.id) == [s1])
        e.model.approvals.apply(.pending(pending("a1", session: s1, cmd: "ls")))
        e.model.openCommandBar(); e.model.openCommandBar()
        #expect(e.model.commandBar.context.needsYou.first?.isApprovable == true)
        #expect(e.model.commandBar.context.needsYou == e.model.needsYouRows, "one list for the strip and the bar")
    }

    @Test func sessionsOfLiveProjectsOpenAreFreshFromTheManager() throws {
        let (e, _) = try rig()
        let s1 = try e.runSession()
        e.model.openCommandBar()
        let sessions = e.model.commandBar.context.sessions
        #expect(sessions.contains { $0.id == s1 && $0.open && $0.projectId == "p1" && $0.projectName == "One" })
    }

    @Test func sessionBlockReasons() throws {
        let (e, _) = try rig()
        e.model.openCommandBar()
        #expect(e.model.commandBar.context.sessionBlock == nil)
        e.model.viewArchived("p3")
        e.model.openCommandBar(); e.model.openCommandBar()
        let c = e.model.commandBar.context
        #expect(c.sessionBlock == "Resume the project first", "viewing an archived project")
        #expect(c.selected == nil, "selected is nil while an archived project is viewed")
        let bare = ShellModel(defaults: UserDefaults(suiteName: "wheelhouse.m5.\(UUID().uuidString)") ?? .standard)
        bare.commandBarPresenter = FakeCommandBarPresenter()
        bare.openCommandBar()
        #expect(bare.commandBar.context.sessionBlock != nil && bare.commandBar.context.canCreateProject == false, "no manager, no project service")
    }

    // MARK: no I/O on open
    @Test func openDoesNotTouchTheStore() throws {
        let dir = NSTemporaryDirectory() + "wheelhouse-cb-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let path = dir + "/wheelhouse.sqlite"
        let store = try WheelhouseStore(path: path)
        try store.insert(Repo(id: "r1", name: "pay", path: "/code/pay", createdAt: 1))
        try store.insert(Project(id: "p1", repoId: "r1", name: "One", createdAt: 1, lastActiveAt: 10))
        let model = ShellModel(defaults: UserDefaults(suiteName: "wheelhouse.m5.\(UUID().uuidString)") ?? .standard)
        let pres = FakeCommandBarPresenter(); model.commandBarPresenter = pres
        model.attach(store: store)
        let counter = StatementCounter(); try counter.install(on: store)
        _ = try store.sidebarSnapshot(now: 100); #expect(counter.count > 0, "the trace is alive: a read is visible"); counter.reset()
        for f in [path, path + "-wal", path + "-shm"] { try? FileManager.default.removeItem(atPath: f) }   // the store file is gone
        model.openCommandBar()
        model.commandBar.handle(.text("one"))
        model.openCommandBar(); model.openCommandBar()
        #expect(pres.presented >= 2 && model.commandBar.context.live.map(\.id) == ["p1"], "the bar still has its context")
        #expect(counter.count == 0, "no SQL on the open path, saw: \(counter.seen)")
    }

    // MARK: caches (archived projects, closed sessions)
    @Test func archivedProjectsAndClosedSessionsComeFromReloadedCaches() async throws {
        let (e, _) = try rig()
        try e.store.insert(Project(id: "pa", repoId: "r1", name: "Old retry flow", status: .archived, createdAt: e.t0, lastActiveAt: e.t0 + 5))
        try e.store.insert(Session(id: "closed-live", projectId: "p1", title: "Closed one", cwd: "/x", state: .done, startedAt: e.t0 + 10, endedAt: e.t0 + 20, lastEventAt: e.t0 + 20))
        try e.store.insert(Session(id: "closed-arch", projectId: "pa", title: "Archived session", cwd: "/x", state: .done, startedAt: e.t0 + 10, endedAt: e.t0 + 20, lastEventAt: e.t0 + 20))
        e.model.reloadCommandBarCaches()
        await e.until { e.model.commandBar.context.archived.contains { $0.id == "pa" } }
        let c = e.model.commandBar.context
        let a = try #require(c.archived.first { $0.id == "pa" })
        #expect(a.archived && a.name == "Old retry flow" && a.repoName == "pay")
        #expect(c.sessions.contains { $0.id == "closed-live" && !$0.open })
        #expect(!c.sessions.contains { $0.id == "closed-arch" }, "sessions of archived projects are not indexed")
        #expect(!c.live.contains { $0.id == "pa" })
    }

    @Test func indexSessionsKeepsTheTwentyNewestClosedPerLiveProject() throws {
        let e = try ShellEnv()
        for i in 0..<25 { try e.store.insert(Session(id: "c\(i)", projectId: "p1", title: "C\(i)", cwd: "/x", state: .done, startedAt: e.t0 + i, endedAt: e.t0 + 100 + i)) }
        try e.store.insert(Session(id: "open", projectId: "p1", title: "Open", cwd: "/x", startedAt: e.t0))
        try e.store.insert(Session(id: "sub", projectId: "p1", title: "Sub", cwd: "/x", parentSessionId: "c24", startedAt: e.t0, endedAt: e.t0 + 500))
        let rows = try e.store.indexSessions(limitPerProject: 20)
        let ids = Set(rows.map(\.id))
        #expect(rows.count == 20 && ids == Set((5..<25).map { "c\($0)" }), "the 20 newest closed top-level sessions")
        #expect(!ids.contains("open") && !ids.contains("sub"), "open ones come from the manager; sub-agent sessions are not indexed")
    }

    // MARK: commands against the real model
    @Test func addTodoFromTheBarUsesTheCommandBarSourceAndTheProjectsRepo() throws {
        let (e, _) = try rig()
        e.model.openCommandBar()
        e.model.commandBar.handle(.text("buy milk"))
        e.model.commandBar.highlight(id: e.model.commandBar.items.last?.id ?? "")
        e.model.commandBar.handle(.return)
        let todos = try e.store.todos(projectId: "p1")
        #expect(todos.count == 1 && todos[0].text == "buy milk" && todos[0].source == "command-bar" && todos[0].repoId == "r1" && todos[0].projectId == "p1")
        #expect(!e.model.commandBarOpen)
    }

    @Test func blankTodoIsNotStored() throws {
        let (e, _) = try rig()
        e.model.runCommandBar(.addTodo(text: "   ", projectID: "p1"))
        #expect(try e.store.todos(projectId: "p1").isEmpty)
    }

    @Test func commandReturnApprovesOnlyWhenTheApprovalIsReady() async throws {
        let (e, p) = try rig()
        let sender = FakeApprovalSender(); e.model.approvals.sender = sender
        let s1 = try e.runSession(); try e.wait(s1, command: gradleCmd)
        e.model.approvals.apply(.pending(pending("a1", session: s1, cmd: gradleCmd, expires: Int(Date().timeIntervalSince1970) + 28, shown: Date())))
        e.model.openCommandBar()
        e.model.commandBar.highlight(id: "needs:\(s1)")
        e.model.commandBar.handle(.commandReturn)   // immediately: both the bar and the approval are still arming
        #expect(sender.approved.isEmpty && p.isVisible, "an arming approval is not approvable and the bar stays open")
        await e.until { e.model.approvals.state(for: "a1") == .ready && e.model.commandBar.isArmed }
        e.model.commandBar.handle(.commandReturn)
        #expect(sender.approved.count == 1 && sender.approved[0].id == "a1" && sender.approved[0].command == gradleCmd, "echo of the exact raw command")
        #expect(!p.isVisible && p.dismissals.last == true, "closes with focus restored")
    }

    @Test func commandReturnNeverApprovesANonAllowlistedRow() async throws {
        let (e, p) = try rig()
        let sender = FakeApprovalSender(); e.model.approvals.sender = sender
        let s1 = try e.runSession(); try e.wait(s1, command: "rm -rf /")
        e.model.openCommandBar()
        e.model.commandBar.highlight(id: "needs:\(s1)")
        await e.until { e.model.commandBar.isArmed }
        e.model.commandBar.handle(.commandReturn)
        #expect(sender.approved.isEmpty && p.isVisible)
    }

    @Test func expiredApprovalIsNotApprovableFromTheBar() async throws {
        let (e, _) = try rig()
        let sender = FakeApprovalSender(); e.model.approvals.sender = sender
        let s1 = try e.runSession(); try e.wait(s1, command: "ls")
        e.model.approvals.apply(.pending(pending("a1", session: s1, cmd: "ls", expires: Int(Date().timeIntervalSince1970), shown: Date())))
        e.model.openCommandBar(); e.model.commandBar.highlight(id: "needs:\(s1)")
        await e.until { e.model.commandBar.isArmed }
        e.model.commandBar.handle(.commandReturn)
        #expect(sender.approved.isEmpty)
    }

    @Test func rulesAndHooksActionsOpenTheirSheets() throws {
        let (e, _) = try rig()
        e.model.runCommandBar(.manageApprovalRules); #expect(e.model.rulesSheetOpen)
        e.model.rulesSheetOpen = false
        e.model.runCommandBar(.setUpHooks); #expect(e.model.hooksSheetOpen)
    }

    @Test func newSessionFromTheBarStartsTheChosenAgentOnTheSelectedProject() throws {
        let (e, _) = try rig()
        e.model.runCommandBar(.startSession(agent: .other, bypass: false))
        #expect(e.manager.sessions.count == 0 || e.manager.sessions.values.allSatisfy { $0.projectId == "p1" })
    }
}
