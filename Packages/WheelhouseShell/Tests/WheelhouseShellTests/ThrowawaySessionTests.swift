import Testing
import AppKit
import Foundation
import GRDB
@testable import WheelhouseCore
import WheelhouseAgents
@testable import WheelhouseShell

// docs/contracts/mt.md T5 and section 3: a throwaway session is an ordinary session that runs in the repo's main checkout.

@MainActor @Suite struct ThrowawaySessionTests {
    @Test func sessionCwdIsRepoPath() throws {
        let e = try ShellEnv(); try e.makeThrowaway()
        // worktree_path is only a mirror: even a stale value never decides
        try e.store.db.write { try $0.execute(sql: "UPDATE projects SET worktree_path = '/stale/elsewhere' WHERE id = ?", arguments: [twID]) }
        let id = try #require(e.manager.newSession(projectId: twID, agent: .other))
        #expect(try e.store.session(id: id)?.cwd == "/code/pay" && e.store.session(id: id)?.projectId == twID)
        let real = try #require(e.manager.newSession(projectId: "p1", agent: .other))
        #expect(try e.store.session(id: real)?.cwd == "/code/pay-b1", "real projects still use their worktree")
        #expect(e.backend.started == [id, real])
    }

    @Test func cwdFollowsRelocatedRepo() throws {
        let e = try ShellEnv(); try e.makeThrowaway()
        try e.store.updateRepoPath(id: "r1", path: "/moved/pay")
        let id = try #require(e.manager.newSession(projectId: twID, agent: .other))
        #expect(try e.store.session(id: id)?.cwd == "/moved/pay")
    }

    @Test func bypassNotDefaultNotPersisted() async throws {
        let e = try ShellEnv(); e.detectAgents()
        e.model.openThrowawayPicker()
        e.model.chooseAgent(.claude, bypass: false)
        #expect(await eventually { e.manager.sessions.count == 1 })
        #expect(e.manager.bypass.isEmpty, "never the default")
        e.model.openThrowawayPicker()
        e.model.chooseAgent(.claude, bypass: true)
        #expect(await eventually { e.manager.sessions.count == 2 })
        let b = try #require(e.manager.bypass.first)
        #expect(e.manager.bypass.count == 1 && e.manager.sessions[b]?.projectId == twID)
        // a resume starts with normal prompts
        e.manager.close(sessionId: b)
        e.manager.resume(sessionId: b)
        #expect(!e.manager.bypass.contains(b))
        // and a fresh picker offers no remembered bypass
        e.model.openThrowawayPicker(); e.model.chooseAgent(.claude, bypass: false)
        #expect(await eventually { e.manager.sessions.count == 3 })
        #expect(e.manager.bypass.isEmpty)
    }

    @Test func bypassOnlyWhereSupported() async throws {
        let e = try ShellEnv(); e.detectAgents()
        e.model.openThrowawayPicker()
        e.model.chooseAgent(.pi, bypass: true)   // Pi has no bypass: refused outright, never downgraded to a normal start
        try await Task.sleep(for: .milliseconds(150))
        #expect(e.backend.started.isEmpty && e.allSessionCount == 0 && e.model.agentPickerOpen)
        #expect(try e.rowCount() == 0, "nothing was written for a refused choice")
    }

    @Test func emptyThrowawaySessionDiscardedKeepsProjectRow() throws {
        let e = try ShellEnv(); try e.makeThrowaway()
        let id = try #require(e.manager.newSession(projectId: twID, agent: .other))
        try e.store.recordEvent(sessionId: id, kind: "sessionStarted", payloadJSON: nil, at: e.t0 + 70)   // hooks proven, no prompt
        e.manager.close(sessionId: id)
        #expect(try e.store.session(id: id) == nil, "discarded")
        #expect(try e.store.project(id: twID)?.status == .live, "the throwaway project is never deleted")
        #expect(try e.rowCount() == 1)
    }

    @Test func throwawayTabsReloadedAfterRelaunch() throws {
        let e = try ShellEnv(); try e.makeThrowaway()
        try e.store.insert(Session(id: "open1", projectId: twID, agent: .other, title: "Fake agent 1", cwd: "/code/pay", startedAt: e.t0 + 70))
        // a second process: new model + manager over the same store
        let d = UserDefaults(suiteName: "wheelhouse.tw.\(UUID().uuidString)") ?? .standard
        let model = ShellModel(defaults: d)
        model.attach(store: e.store, git: e.git, pullRequests: FakePullRequestSource(), folderPicker: e.picker)
        let backend = RecordingBackend()
        let mgr = SessionManager(store: e.store, backend: backend, socketPath: "/tmp/h.sock",
                                 adapter: { _ in FakeAgentAdapter(environment: [:]) as AgentAdapter }, now: { e.t0 + 900 }, newID: { "n1" })
        model.attach(manager: mgr)
        model.select(projectID: twID)
        #expect(mgr.sessions["open1"] != nil, "loaded with every live project's open sessions, throwaways included")
        #expect(!mgr.running.contains("open1") && backend.started.isEmpty, "returns as Not running")
        #expect(model.center.tabs.contains(.session("open1")))
        mgr.resume(sessionId: "open1")
        #expect(mgr.running.contains("open1") && mgr.sessions["open1"]?.cwd == "/code/pay")
    }

    @Test func needsYouAndApprovalLikeAnySession() async throws {
        _ = NSApplication.shared
        let e = try ShellEnv(); try e.makeThrowaway()
        try await Task.sleep(for: .milliseconds(300))   // let the store observation deliver its (stale) snapshot first, so it cannot reset the selection mid-test
        let sender = FakeApprovalSender(); e.model.approvals.sender = sender
        await e.selectStably(twID)
        let id = try e.runSession(project: twID)
        try e.wait(id, command: gradleCmd)
        #expect(e.model.snapshot.needsYou.first { $0.id == id }?.projectName == "Throwaway · pay")
        e.model.select(projectID: "p1")
        #expect(e.model.jumpToNextNeedsYou() == twID && e.model.selectedProjectID == twID, "⌘U reaches it")
        e.model.select(tab: .session(id))
        e.model.approvals.apply(.pending(pending("a1", session: id, cmd: gradleCmd, expires: Int(Date().timeIntervalSince1970) + 28, shown: Date().addingTimeInterval(-5))))
        #expect(await eventually { e.model.approvals.state(for: "a1") == .ready })
        // the pane's bar becoming visible re-arms the clock (M5 rule), so let the arming delay pass again before the key
        try await Task.sleep(for: .milliseconds(600))
        #expect(await eventually { e.model.approvals.state(for: "a1") == .ready })
        // under load the re-arm can land late: retry the key (a press while arming sends nothing), count only the one that goes out
        var pressed = false
        for _ in 0..<40 where !pressed {
            // a late store-observation snapshot (taken before the throwaway row existed) can reset the selection under load: reselect, like the user would
            if e.model.selectedProjectID != twID { e.model.select(projectID: twID); e.model.select(tab: .session(id)) }
            pressed = e.model.approveSelectedPane(); if !pressed { try await Task.sleep(for: .milliseconds(50)) } }
        #expect(pressed)
        #expect(sender.approved.map(\.command) == [gradleCmd], "byte-exact echo of what the user saw")
        #expect(sender.approved.count == 1)
    }
}
