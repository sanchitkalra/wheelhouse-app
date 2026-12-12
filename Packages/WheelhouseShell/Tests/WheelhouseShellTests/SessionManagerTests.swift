import Testing
import SwiftUI
import Foundation
import WheelhouseCore
import WheelhouseAgents
import WheelhouseTerminal
@testable import WheelhouseShell

@MainActor final class FakeBackend: TerminalBackend {
    var started: [(id: String, launch: TerminalLaunch)] = []
    var exits: [String: (Int32?) -> Void] = [:]
    var released: [String] = [], focused: [String] = []
    var focusedTerminal: String?
    func focusedID() -> String? { focusedTerminal }
    func start(id: String, launch: TerminalLaunch, onExit: @escaping (Int32?) -> Void) { started.append((id, launch)); exits[id] = onExit }
    func release(id: String) { released.append(id) }
    func focus(id: String) { focused.append(id) }
    func terminalView(id: String) -> AnyView { AnyView(EmptyView()) }
    func shellView(id: String, cwd: String?) -> AnyView { AnyView(EmptyView()) }
}

@MainActor
struct SessionManagerTests {
    let store: WheelhouseStore, backend = FakeBackend()
    let claudeHome = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var n = 0
    init() throws {
        store = try WheelhouseStore(path: nil)
        try store.insert(Repo(id: "r", name: "repo", path: "/code/repo", createdAt: 1))
        try store.insert(Project(id: "p", repoId: "r", name: "proj", createdAt: 1, lastActiveAt: 1))
        try store.insert(Project(id: "pw", repoId: "r", name: "wt", worktreePath: "/code/wt", createdAt: 1, lastActiveAt: 1))
    }
    func manager(grace: Duration = .seconds(60)) -> SessionManager {
        var i = 0
        let m = SessionManager(store: store, backend: backend, socketPath: "/tmp/h.sock",
                              adapter: { ($0 == .claude ? ClaudeCodeAdapter(environment: ["WHEELHOUSE_CLAUDE_HOME": claudeHome.path]) : FakeAgentAdapter(environment: ["WHEELHOUSE_FAKE_AGENT": "/h/fake-agent"])) as AgentAdapter },
                              now: { 100 }, newID: { i += 1; return "s\(i)" }, hookGrace: grace)
        return m
    }

    /// A Dock launch has no login PATH: the terminal must be given the absolute CLI path, for new sessions and resumes.
    @Test func launchUsesAbsoluteAgentPath() throws {
        let m = manager()
        m.quickLookup = { "/q/" + $0 }   // detection not finished yet: common-dir fallback
        let a = try #require(m.newSession(projectId: "p", agent: .claude))
        #expect(backend.started[0].launch.command == "/q/claude")
        m.agentPaths = [.claude: "/detected/claude"]
        m.close(sessionId: a)
        let b = try #require(m.newSession(projectId: "p", agent: .claude))
        try store.setAgentSessionId(id: b, "abc"); try store.endSession(id: b, state: .idle, at: 100)
        m.close(sessionId: b); m.resume(sessionId: b)
        #expect((backend.started.last?.launch.command ?? "").hasPrefix("/detected/claude --resume"))
    }

    @Test func launchSpecAndRow() throws {
        let m = manager()
        let id = try #require(m.newSession(projectId: "pw", agent: .claude))
        let s = try #require(try store.session(id: id))
        #expect(s.title == "Claude Code 1" && s.cwd == "/code/wt" && s.state == .idle && s.endedAt == nil)
        let l = try #require(backend.started.first).launch
        #expect(l.command == "claude" && l.cwd == "/code/wt")
        #expect(l.env["WHEELHOUSE_SESSION_ID"] == id && l.env["WHEELHOUSE_SOCKET"] == "/tmp/h.sock")
        let f = try #require(m.newSession(projectId: "p", agent: .other))   // no worktree: repo path
        #expect(try store.session(id: f)?.title == "Fake agent 1")   // n = open sessions in that project + 1
        #expect(try store.session(id: f)?.cwd == "/code/repo")
        #expect(backend.started[1].launch.command == "/h/fake-agent")
        #expect(m.running == [id, f])
    }

    @Test func exitStates() throws {
        let m = manager()
        let ok = try #require(m.newSession(projectId: "p", agent: .other)), bad = try #require(m.newSession(projectId: "p", agent: .other))
        backend.exits[ok]?(0); backend.exits[bad]?(1)
        #expect(try store.session(id: ok)?.state == .idle)
        #expect(try store.session(id: ok)?.endedAt == 100)
        #expect(try store.session(id: bad)?.state == .error)
        #expect(m.running.isEmpty)
        #expect(m.paneSessions().first { $0.id == bad }?.run == .ended && backend.released.sorted() == [bad, ok].sorted())
        let hd = try #require(m.newSession(projectId: "p", agent: .other))   // code unknown, wheelhoused stored error from SessionEnd
        try store.setSessionState(id: hd, state: .error, reason: nil, at: 100)
        backend.exits[hd]?(nil)
        #expect(try store.session(id: hd)?.state == .error)
        backend.exits[bad]?(1)   // second exit report is ignored
        #expect(backend.released.count == 3)
    }

    @Test func resumeUsesAgentSessionIdElseFreshLaunch() throws {
        let m = manager()
        let c = try #require(m.newSession(projectId: "p", agent: .claude))
        try store.setAgentSessionId(id: c, "abc")
        backend.exits[c]?(0)
        m.resume(sessionId: c)   // no transcript on disk (nothing was ever sent): a fresh launch, not "No conversation found"
        #expect(backend.started.last?.launch.command == "claude")
        backend.exits[c]?(0)
        let dir = claudeHome.appendingPathComponent("projects/-code-repo")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent("abc.jsonl"))
        m.resume(sessionId: c)
        #expect(backend.started.last?.launch.command == "claude --resume abc")
        #expect(try store.session(id: c)?.endedAt == nil)
        let f = try #require(m.newSession(projectId: "p", agent: .other))
        backend.exits[f]?(0)
        m.resume(sessionId: f)   // fake agent is not resumable: fresh launch
        #expect(backend.started.last?.launch.command == "/h/fake-agent" && m.running.contains(f))
        let before = backend.started.count
        m.resume(sessionId: f)   // already running: no-op
        #expect(backend.started.count == before)
    }

    @Test func launchListsOpenSessionsDetached() throws {
        try store.insert(Session(id: "o1", projectId: "p", title: "A", cwd: "/", state: .working, startedAt: 5))
        try store.insert(Session(id: "o2", projectId: "p", title: "B", cwd: "/", state: .waiting, startedAt: 6))
        try store.insert(Session(id: "gone", projectId: "p", title: "C", cwd: "/", startedAt: 1, endedAt: 2))
        let m = manager()
        m.start(projectIds: ["p"])
        #expect(m.tabs(for: "p").map(\.id) == ["o1", "o2"] && m.tabs(for: "p").allSatisfy { $0.state == .idle })
        #expect(m.paneSessions().allSatisfy { $0.run == .notRunning } && backend.started.isEmpty)
    }

    @Test func closeEndsRowAndKills() throws {
        let m = manager()
        let id = try #require(m.newSession(projectId: "p", agent: .other))
        try store.recordEvent(sessionId: id, kind: "working", payloadJSON: nil, at: 100)   // it got a prompt: not empty
        m.close(sessionId: id)
        #expect(m.sessions[id] == nil && backend.released == [id])
        #expect(try store.session(id: id)?.endedAt == 100)
    }

    @Test func closeOfRenamedSessionEndsInsteadOfDeleting() throws {
        let m = manager()
        let id = try #require(m.newSession(projectId: "p", agent: .other))
        try store.recordEvent(sessionId: id, kind: "sessionStarted", payloadJSON: nil, at: 100)
        try store.setSessionTitle(id: id, "Refactor the parser")
        m.close(sessionId: id)
        #expect(try store.session(id: id)?.endedAt == 100)
    }

    @Test func closeOfSessionWithNoEventsEndsItBecauseHooksNeverProvedItEmpty() throws {
        let m = manager()
        let id = try #require(m.newSession(projectId: "p", agent: .other))
        #expect(try !store.isEmptySession(id: id))
        m.close(sessionId: id)
        #expect(try store.session(id: id)?.endedAt == 100)
    }

    @Test func closeOfEmptySessionDeletesItAndKills() throws {
        let m = manager()
        let id = try #require(m.newSession(projectId: "p", agent: .other))
        try store.recordEvent(sessionId: id, kind: "sessionStarted", payloadJSON: nil, at: 100)   // hooks worked, no prompt
        #expect(try store.isEmptySession(id: id))
        m.close(sessionId: id)
        #expect(try store.session(id: id) == nil)          // deleted, no end row
        #expect(m.sessions[id] == nil && backend.released == [id] && m.running.isEmpty)
    }

    @Test func closeOfEmptyDetachedOpenSessionAlsoDeletes() throws {
        try store.insert(Session(id: "o", projectId: "p", title: "Claude Code 1", cwd: "/", state: .idle, startedAt: 5))
        try store.recordEvent(sessionId: "o", kind: "sessionStarted", payloadJSON: nil, at: 6)
        let m = manager(); m.start(projectIds: ["p"])
        m.close(sessionId: "o")
        #expect(try store.session(id: "o") == nil && m.sessions["o"] == nil)
    }

    @Test func removeKillsDeletesAndDropsBookkeeping() throws {
        let m = manager()
        let id = try #require(m.newSession(projectId: "p", agent: .claude, mode: .bypassPermissions))
        try store.recordEvent(sessionId: id, kind: "working", payloadJSON: nil, at: 100)   // history exists: remove still deletes it
        try store.addTodo(text: "keep", projectId: "p", id: "t", now: 1)
        #expect(m.bypass.contains(id))
        m.remove(sessionId: id)
        #expect(try store.session(id: id) == nil)
        #expect(m.sessions[id] == nil && !m.bypass.contains(id) && !m.hooksMissing.contains(id) && m.running.isEmpty)
        #expect(backend.released == [id])
        #expect(try store.todos(projectId: "p").map(\.id) == ["t"])
        m.remove(sessionId: id)   // already gone: no crash
    }

    /// Bulk clear from the manager skips tabs this run still shows, even when they are ended + empty.
    @Test func clearEmptySkipsSessionsStillInTheManager() throws {
        for (id, ended) in [("gone", 2), ("tab", nil)] as [(String, Int?)] {
            try store.insert(Session(id: id, projectId: "p", title: "Claude Code 1", cwd: "/", startedAt: 1, endedAt: ended))
            try store.recordEvent(sessionId: id, kind: "sessionStarted", payloadJSON: nil, at: 1)
        }
        let m = manager()
        m.start(projectIds: ["p"])                                   // "tab" is open: the manager tracks it
        try store.endSession(id: "tab", state: .idle, at: 2)         // ended behind the manager's back, still shown as a tab
        #expect(m.clearEmpty(projectId: "p") == 1)
        #expect(try store.session(id: "gone") == nil && store.session(id: "tab") != nil)
    }

    @Test func removeDeletesChildSessionRowsToo() throws {
        let m = manager()
        let parent = try #require(m.newSession(projectId: "p", agent: .other))
        try store.insert(Session(id: "kid", projectId: "p", title: "sub", cwd: "/", parentSessionId: parent, startedAt: 5))
        m.remove(sessionId: parent)
        #expect(try store.session(id: parent) == nil && store.session(id: "kid") == nil)
        #expect(backend.released == [parent] && m.running.isEmpty)
    }

    @Test func removeEndedSessionNeverRunning() throws {
        try store.insert(Session(id: "old", projectId: "p", title: "Done thing", cwd: "/", startedAt: 1, endedAt: 2))
        let m = manager(); m.start(projectIds: ["p"])
        m.remove(sessionId: "old")
        #expect(try store.session(id: "old") == nil && backend.released.isEmpty)
    }

    /// The rename fix: the title poll re-reads rows each tick, so an agentSessionId that only reached the store (written by wheelhoused)
    /// after the manager cached the row still gets the transcript's /rename title.
    @Test func titlePollPicksUpAgentIdWrittenOnlyToTheStore() async throws {
        let m = manager()
        let id = try #require(m.newSession(projectId: "p", agent: .claude))
        #expect(m.sessions[id]?.agentSessionId == nil)
        try store.setAgentSessionId(id: id, "abc")     // wheelhoused wrote it; the manager's cache does not know
        let dir = claudeHome.appendingPathComponent("projects/-code-repo")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"type":"custom-title","customTitle":"Parser rewrite"}"#.utf8).write(to: dir.appendingPathComponent("abc.jsonl"))
        await m.refreshTitles()
        #expect(try store.session(id: id)?.title == "Parser rewrite")
        #expect(m.sessions[id]?.title == "Parser rewrite")
    }

    @Test func hookBannerAfterGraceUnlessEventSeen() async throws {
        let m = manager(grace: .milliseconds(30))
        let a = try #require(m.newSession(projectId: "p", agent: .claude)), b = try #require(m.newSession(projectId: "p", agent: .claude))
        m.noteHook(sessionId: b)
        for _ in 0..<100 where m.hooksMissing.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(m.hooksMissing == [a] && m.hooksSeen == [b] && m.hookEvents == 1)
        m.noteHook(sessionId: a)
        #expect(m.hooksMissing.isEmpty)
    }

    @Test func modelRefreshAndSessionTabs() async throws {
        let d = UserDefaults(suiteName: "wheelhouse.test.\(UUID().uuidString)") ?? .standard
        let model = ShellModel(defaults: d)
        model.attach(store: store)
        #expect(model.snapshot.liveCount == 2)
        try store.insert(Project(id: "p3", repoId: "r", name: "late", createdAt: 1, lastActiveAt: 9))
        model.refresh()
        #expect(model.snapshot.liveCount == 3)
        model.attach(manager: manager())
        model.select(projectID: "p")
        model.startSession(agent: .other)
        let id = try #require(backend.started.first?.id)
        #expect(model.center.selected == .session(id) && model.center.tabs.contains(.session(id)))
        try store.setSessionState(id: id, state: .waiting, reason: "Permission · ls", at: 101)   // wheelhoused writes elsewhere
        model.refresh()
        #expect(model.manager?.sessions[id]?.state == .waiting && model.snapshot.needsYou.first?.id == id)
        #expect(model.statusInfo(fixture: false).state == .waiting)
        model.select(projectID: "pw")   // other project: its tabs only; terminal keeps running
        #expect(!model.center.tabs.contains(.session(id)) && model.manager?.running.contains(id) == true)
        #expect(model.jumpToNextNeedsYou() == "p" && model.center.selected == .session(id))
    }

    /// ⌘T / ⌘2 / ⌘W act on whichever area has focus: dock shell → dock command, agent → agent tabs.
    @Test func shortcutsFollowFocus() throws {
        let model = ShellModel(defaults: UserDefaults(suiteName: "wheelhouse.test.\(UUID().uuidString)") ?? .standard)
        model.attach(store: store); model.attach(manager: manager()); model.select(projectID: "p")
        backend.focusedTerminal = "dock:p:shell-1"
        let seq = model.dockCommand.seq
        model.newSession(); #expect(backend.started.isEmpty && model.dockCommand == .init(seq: seq + 1, kind: .new))
        model.selectTab(number: 2); #expect(model.dockCommand.kind == .select(2) && model.center.selected == .project)
        model.closeCurrent(); #expect(model.dockCommand.kind == .close)
        backend.focusedTerminal = nil
        model.newSession(); #expect(model.agentPickerOpen && backend.started.isEmpty)   // agent focused: ⌘T opens the picker, starts nothing yet
        model.reopenClosedSession(); #expect(model.dockCommand.kind != .reopen)   // agent focused: reopens an agent session, not a shell
        backend.focusedTerminal = "dock:p:shell-1"
        model.reopenClosedSession(); #expect(model.dockCommand.kind == .reopen)   // dock focused: reopens a shell
        backend.focusedTerminal = nil
        let t = model.dockFocusTick; model.layout.dockOpen = false
        model.toggleDock(); #expect(model.layout.dockOpen && model.dockFocusTick == t + 1)   // ⌘J into the dock moves focus there
    }

    /// Picker: normal start has no bypass flag; bypass adds Claude's flag; agents without a bypass mode never get one.
    @Test func pickerStartsNormalOrBypass() throws {
        let model = ShellModel(defaults: UserDefaults(suiteName: "wheelhouse.test.\(UUID().uuidString)") ?? .standard)
        model.attach(store: store); model.attach(manager: manager()); model.select(projectID: "p")
        #expect(model.pickerAgents.isEmpty && model.agentsStillLooking)
        model.installedAgents = [.claude: "/bin/claude", .pi: "/bin/pi"]
        #expect(model.pickerAgents.map(\.id) == [.claude, .pi] || model.pickerAgents.first?.id == .claude)
        model.chooseAgent(.claude, bypass: false)
        #expect(backend.started.last?.launch.command == "claude" && model.manager?.bypass.isEmpty == true)
        model.chooseAgent(.claude, bypass: true)
        #expect(backend.started.last?.launch.command == "claude --dangerously-skip-permissions" && model.manager?.bypass.count == 1)
        let n = backend.started.count; model.agentPickerOpen = true
        model.chooseAgent(.pi, bypass: true)   // pi has no bypass: refused outright (never silently downgraded to a normal start)
        #expect(backend.started.count == n && model.agentPickerOpen && model.manager?.bypass.count == 1)
    }
}
