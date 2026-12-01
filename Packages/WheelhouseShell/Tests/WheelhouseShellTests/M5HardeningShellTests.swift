import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseShell

// Hardening round (C2/B2 and N-series UI behaviour) against the current implementation, injected clocks wherever the API allows.

@MainActor @Suite struct ApprovalArmingTests {
    let clock = TestClock()
    func center() -> ApprovalCenter { ApprovalCenter(clock: { [clock] in clock.now }) }
    var exp: Int { Int(t0.timeIntervalSince1970) + 28 }

    @Test func passedInShownAtIsIgnoredTheCentersClockWins() {
        let c = center()
        c.apply(.pending(pending(shown: t0.addingTimeInterval(-3600))))   // a "long ago" shownAt must not pre-arm the control
        #expect(c.state(for: "a1") == .arming)
        #expect(c.pending[0].shownAt == t0)
        clock.advance(0.35); #expect(c.state(for: "a1") == .ready)
    }

    @Test func rearmRestartsTheDelayForEveryApproval() {
        let c = center(); let s = FakeApprovalSender(); c.sender = s
        c.apply(.pending(pending("a1", session: "s1"))); c.apply(.pending(pending("a2", session: "s2")))
        clock.advance(5)
        #expect(c.state(for: "a1") == .ready && c.state(for: "a2") == .ready)
        c.rearm()   // the pane was selected / an overlay closed: the user has not seen it yet
        #expect(c.armFloor == clock.now)
        #expect(c.state(for: "a1") == .arming && c.state(for: "a2") == .arming)
        #expect(c.approve(id: "a1") == false && s.approved.isEmpty)
        clock.advance(0.349); #expect(c.state(for: "a1") == .arming)
        clock.advance(0.001); #expect(c.state(for: "a1") == .ready && c.approve(id: "a1") && s.approved.count == 1)
    }

    @Test func effectiveRaisesShownAtToTheFloorAndNeverLowersIt() {
        let c = center(); c.apply(.pending(pending()))
        clock.advance(10); c.rearm()
        #expect(c.effective(c.pending[0]).shownAt == clock.now)
        let later = pending(shown: clock.now.addingTimeInterval(50))
        #expect(c.effective(later).shownAt == later.shownAt)
    }

    @Test func rearmDoesNotExtendExpiry() {
        let c = center(); c.apply(.pending(pending()))
        clock.now = Date(timeIntervalSince1970: Double(exp) - 0.2); c.rearm()
        #expect(c.state(for: "a1") == .expired, "expiry always wins over arming")
    }

    @Test func approvalVisibilityRearmsOnTheModel() async throws {
        let e = try ShellEnv(); let sender = FakeApprovalSender(); e.model.approvals.sender = sender
        let s1 = try e.runSession(), s2 = try e.runSession()
        try e.wait(s1, command: "echo one"); try e.wait(s2, command: "echo two")
        let exp = Int(Date().timeIntervalSince1970) + 28
        e.model.approvals.apply(.pending(pending("A1", session: s1, cmd: "echo one", expires: exp)))
        e.model.approvals.apply(.pending(pending("A2", session: s2, cmd: "echo two", expires: exp)))
        e.model.select(tab: .session(s1))
        await e.until { e.model.approvals.state(for: "A1") == .ready }
        e.model.select(tab: .session(s2))   // the approve key now targets a different approval: it must re-arm
        await e.until { e.model.approvals.armFloor > Date().addingTimeInterval(-0.3) }
        #expect(e.model.approveSelectedPane() == false && sender.approved.isEmpty, "a freshly targeted approval is arming")
        await e.until { e.model.approvals.state(for: "A2") == .ready }
        #expect(e.model.approveSelectedPane() == true && sender.approved.map(\.id) == ["A2"])
    }
}

@MainActor @Suite struct SelectedPaneApprovalConditionTests {
    func rig() async throws -> (ShellEnv, String) {
        let e = try ShellEnv()
        let s1 = try e.runSession(); try e.wait(s1, command: "ls")
        e.model.approvals.apply(.pending(pending("a1", session: s1, cmd: "ls", expires: Int(Date().timeIntervalSince1970) + 60)))
        e.model.commandBarPresenter = FakeCommandBarPresenter()
        return (e, s1)
    }

    @Test func nilWhenAnythingCoversTheBar() async throws {
        let (e, s1) = try await rig()
        let m = e.model
        #expect(m.selectedPaneApproval?.id == "a1")
        m.archiveViewOpen = true; #expect(m.selectedPaneApproval == nil, "Archive overlay"); m.archiveViewOpen = false
        m.openCommandBar(); #expect(m.selectedPaneApproval == nil, "command bar open"); m.openCommandBar()
        for (set, clear) in [({ m.hooksSheetOpen = true }, { m.hooksSheetOpen = false }), ({ m.rulesSheetOpen = true }, { m.rulesSheetOpen = false }),
                             ({ m.agentPickerOpen = true }, { m.agentPickerOpen = false }),
                             ({ m.alwaysAllow = AlwaysAllowRequest(sessionId: s1, command: "ls") }, { m.alwaysAllow = nil })] as [(() -> Void, () -> Void)] {
            set(); #expect(m.selectedPaneApproval == nil, "a sheet is up"); #expect(m.approveSelectedPane() == false); clear()
        }
        #expect(m.selectedPaneApproval?.id == "a1")
    }

    @Test func nilForANonRunningSessionOrAnotherPane() async throws {
        let (e, s1) = try await rig()
        e.manager.close(sessionId: s1)   // the tab is closed: not running
        e.model.refresh()
        #expect(e.model.selectedPaneApproval == nil)
        let (e2, _) = try await rig()
        e2.model.select(tab: .project)
        #expect(e2.model.selectedPaneApproval == nil, "the focused pane is the Project tab")
    }

    @Test func nothingIsSentWhileCovered() async throws {
        let (e, _) = try await rig(); let s = FakeApprovalSender(); e.model.approvals.sender = s
        await e.until { e.model.approvals.state(for: "a1") == .ready }
        e.model.hooksSheetOpen = true
        #expect(e.model.approveSelectedPane() == false && s.approved.isEmpty)
    }
}

@MainActor @Suite struct CommandBarArmingTests {
    final class Rec { var cmds: [CommandBarCommand] = []; var beeps = 0 }
    let clk = TestClock()
    func bar(_ c: CommandBarContext) -> (CommandBarModel, Rec) {
        let m = CommandBarModel(context: c, clock: { [clk] in clk.now }); let r = Rec()
        m.onCommand = { r.cmds.append($0); return true }; m.onBeep = { r.beeps += 1 }
        m.open(); return (m, r)
    }
    let needs = ctx(needs: [needsRow("sA", approvable: true), needsRow("sN", project: "p3", pname: "Three", since: 50)])

    @Test func commandReturnOnApproveRowIsANoOpAndBeepsUntilArmed() {
        let (m, r) = bar(needs)
        m.highlight(id: "needs:sA")
        #expect(!m.isArmed)
        m.handle(.commandReturn)
        #expect(r.cmds.isEmpty && r.beeps == 1, "no approve, one beep")
        clk.advance(0.349); m.handle(.commandReturn)
        #expect(r.cmds.isEmpty && r.beeps == 2)
        clk.advance(0.001); #expect(m.isArmed)
        m.handle(.commandReturn)
        #expect(r.cmds == [.approve(approvalID: "pa-sA"), .close(restoreFocus: true)] && r.beeps == 2)
    }

    @Test func everyOpenAndEveryHighlightChangeRestartsTheClock() {
        let (m, r) = bar(needs)
        m.highlight(id: "needs:sA"); clk.advance(1); #expect(m.isArmed)
        m.highlight(id: "needs:sN"); #expect(!m.isArmed, "a highlight change disarms")
        m.highlight(id: "needs:sA"); #expect(!m.isArmed, "even back to the same row")
        clk.advance(0.4); #expect(m.isArmed)
        m.open(); m.highlight(id: "needs:sA")
        #expect(!m.isArmed, "a fresh open disarms")
        m.handle(.commandReturn); #expect(r.cmds.isEmpty)
    }

    @Test func aDifferentApprovalBehindTheSameRowDisarms() {
        let (m, _) = bar(needs)
        m.highlight(id: "needs:sA"); clk.advance(1); #expect(m.isArmed)
        var c = m.context
        c.needsYou[0] = needsRow("sA", approvable: true, cmd: "other command")   // same session, different pending id/command
        var row = c.needsYou[0]
        if case .approvable(var p) = row.kind { p.id = "pa-new"; row.kind = .approvable(p); c.needsYou[0] = row }
        m.context = c
        #expect(m.highlightedID == "needs:sA" && !m.isArmed, "an in-flight ⌘↩ cannot approve a command it never saw")
    }

    @Test func bypassNewSessionIsArmGated() {
        let (m, r) = bar(ctx())
        m.highlight(id: "action:newSession")
        m.handle(.commandReturn)
        #expect(r.cmds.isEmpty && r.beeps == 1, "⌘↩ is a no-op + beep until armed")
        m.handle(.return)   // the plain ↩ is never gated
        #expect(r.cmds == [.close(restoreFocus: false), .startSession(agent: .claude, bypass: false)])
        r.cmds = []; m.open(); m.highlight(id: "action:newSession"); clk.advance(0.4)
        m.handle(.commandReturn)
        #expect(r.cmds == [.close(restoreFocus: false), .startSession(agent: .claude, bypass: true)])
    }

    @Test func rowHintIsHiddenUntilArmedBySource() {
        let src = SourceFiles.text("CommandBar/CommandBarRow.swift")
        #expect(src.contains("var armed = true") && src.contains("armed ? item.hints : item.hints.filter"))
        #expect(SourceFiles.text("CommandBar/CommandBarView.swift").contains("armed:"))
    }

    // MARK: todo rows
    @Test func plainAddTodoRowEntersTodoModeWithTheQueryAndNeverCreates() {
        for key in [CommandBarKey.return, .commandReturn] {
            let (m, r) = bar(ctx())
            m.handle(.text("todo"))
            m.highlight(id: "action:addTodo")
            m.handle(key)
            #expect(m.isTodoMode && m.query == "todo" && r.cmds.isEmpty, "the plain row never creates a todo (\(key))")
        }
        let (m2, r2) = bar(ctx()); m2.handle(.text("task")); m2.highlight(id: "action:addTodo"); m2.handle(.return)
        #expect(m2.isTodoMode && r2.cmds.isEmpty)
    }

    @Test func onlyTheExplicitQueryRowAddsDirectly() {
        let (m, r) = bar(ctx())
        m.handle(.text("buy milk"))
        #expect(m.items.last?.id == "action:addTodo.query")
        m.highlight(id: "action:addTodo.query"); m.handle(.return)
        #expect(r.cmds == [.close(restoreFocus: true), .addTodo(text: "buy milk", projectID: "p1")])
    }
}

@MainActor @Suite struct AlwaysAllowHardeningTests {
    @Test func requiresAPermissionRowNotAnAskedWait() throws {
        let e = try ShellEnv()
        let s1 = try e.runSession(); try e.wait(s1, command: "ls")
        #expect(e.model.canAlwaysAllowSelected)
        try e.store.setSessionState(id: s1, state: .waiting, reason: "Asked: ok?", at: e.t0Int + 900); e.model.refresh()
        #expect(e.model.needsYouRows.first?.isApprovable == false)
        #expect(!e.model.canAlwaysAllowSelected)
        e.model.requestAlwaysAllow(session: s1)
        #expect(e.model.alwaysAllow == nil, "no rule offered for an Asked wait")
    }

    @Test func confirmWithoutAStoreShowsAnErrorAndCreatesNothing() throws {
        let m = ShellModel(defaults: UserDefaults(suiteName: "wheelhouse.m5.\(UUID().uuidString)") ?? .standard)
        m.permissionRequests["s1"] = PermissionRequestInfo(tool: "Bash", command: "ls", at: 1)
        m.alwaysAllow = AlwaysAllowRequest(sessionId: "s1", command: "ls")
        m.confirmAlwaysAllow()
        let a = try #require(m.alwaysAllow, "the sheet stays up")
        #expect(a.failure?.isEmpty == false, "and says why")
    }

    @Test func accessibilityValuesAndCwdAreSanitised() {
        let bar = SourceFiles.text("Approvals/ApprovalBar.swift"), sheet = SourceFiles.text("Approvals/AlwaysAllowSheet.swift")
        #expect(!sheet.contains("accessibilityValue(request.command)"), "VoiceOver must not read raw hidden characters")
        #expect(!bar.contains("accessibilityValue(raw)"))
        #expect(bar.contains("sanitizeCwd") || SourceFiles.all.contains { $0.text.contains("CommandDisplay.sanitizeCwd") })
        #expect(bar.contains("lines — scroll to read all"))
    }
}
