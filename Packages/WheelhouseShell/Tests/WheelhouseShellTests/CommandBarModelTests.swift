import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseShell

// docs/contracts/m5.md 2.6: the key table via `handle`, esc layering, highlight identity, todo mode.

@MainActor @Suite struct CommandBarModelTests {
    final class Rec { var cmds: [CommandBarCommand] = []; var approveResult = true; var beeps = 0 }
    /// The bar's own arming (a row must be on screen 0.35 s before ⌘↩ acts) runs on this injected clock.
    nonisolated(unsafe) static var lastClock = TestClock()
    /// Lets the highlighted row become armed (>= 0.35 s on screen).
    func arm() { Self.lastClock.advance(0.4) }
    func bar(_ c: CommandBarContext = ctx(archived: [proj("a1", "Old kyc", archived: true)], sessions: [sess("t1", "Fix kyc", project: "p2", pname: "Two")],
                                          needs: [needsRow("sA", approvable: true), needsRow("sN", project: "p3", pname: "Three", title: "Claude Code 3", since: 50)])) -> (CommandBarModel, Rec) {
        let clk = TestClock(); Self.lastClock = clk
        let m = CommandBarModel(context: c, clock: { clk.now }); let r = Rec()
        m.onBeep = { r.beeps += 1 }
        m.onCommand = { cmd in r.cmds.append(cmd); if case .approve = cmd { return r.approveResult }; return true }
        m.open()
        return (m, r)
    }
    func pick(_ m: CommandBarModel, _ id: String) { m.highlight(id: id); #expect(m.highlightedID == id, "row \(id) exists") }
    var go: CommandBarCommand { .close(restoreFocus: false) }

    // MARK: navigation
    @Test func upDownClampWithoutWrap() {
        let (m, _) = bar()
        let ids = m.items.map(\.id)
        #expect(ids.count >= 4 && m.highlightedID == ids[0], "opens on the first row")
        m.handle(.up); #expect(m.highlightedID == ids[0], "no wrap at the top")
        for _ in 0..<(ids.count + 5) { m.handle(.down) }
        #expect(m.highlightedID == ids.last, "no wrap at the bottom")
        m.handle(.up); #expect(m.highlightedID == ids[ids.count - 2])
    }

    @Test func typingResetsHighlightToFirstRowAndAlwaysFilters() {
        let (m, _) = bar()
        m.handle(.down); m.handle(.down)
        m.handle(.text("k"))
        #expect(m.highlightedID == m.items.first?.id && m.query == "k")
        // no single-letter or number shortcuts in the list: digits and letters are filter text
        for ch in ["1", "j", "a", "n", "q"] { m.handle(.text(ch)) }
        #expect(m.query == "k1jaznq".replacingOccurrences(of: "z", with: "") || m.query == "k1janq")
    }

    @Test func highlightFollowsIdAcrossReRanking() {
        let (m, _) = bar()
        pick(m, "project:p2")
        // the context changes (a new, more recent project appears): the same row stays highlighted even though its index moved
        var c = m.context
        c.live.insert(proj("p0", "Brand new", active: 5000), at: 0)
        m.context = c
        #expect(m.highlightedID == "project:p2", "the same row (by id) stays highlighted though its index moved")
        // when the highlighted row is still present it must be kept
        let (m2, _) = bar(ctx())
        m2.highlight(id: "action:newProject")
        var c2 = m2.context; c2.now += 5; c2.live.append(proj("p9", "Nine", active: 1)); m2.context = c2
        #expect(m2.highlightedID == "action:newProject")
        // when it disappears the highlight falls back to the first row (never a dangling id)
        var c3 = m2.context; c3.canCreateProject = true; c3.live = []; c3.selected = nil; m2.context = c3
        #expect(m2.highlightedID.map { id in m2.items.contains { $0.id == id } } == true)
    }

    @Test func handleAlwaysConsumesKnownKeys() {
        let (m, _) = bar()
        for k: CommandBarKey in [.up, .down, .return, .commandReturn, .commandBackslash, .escape, .tab, .backtab, .text("x")] {
            #expect(m.handle(k) == true)
        }
    }

    // MARK: table: Needs you
    @Test func needsYouApprovable() {
        var (m, r) = bar()
        pick(m, "needs:sA")
        m.handle(.return)
        if case .review(let row)? = r.cmds.last { #expect(row.id == "sA") } else { Issue.record("↩ reviews") }
        #expect(r.cmds.first == go, "navigating closes the panel without restoring focus")
        (m, r) = bar(); pick(m, "needs:sA"); arm()
        m.handle(.commandReturn)
        #expect(r.cmds == [.approve(approvalID: "pa-sA"), .close(restoreFocus: true)], "⌘↩ approves by the pending's id, then closes (focus restored)")
        (m, r) = bar(); pick(m, "needs:sA")
        m.handle(.commandBackslash)
        #expect(r.cmds == [go, .openInSplit(sessionID: "sA")])
    }

    @Test func approveThatIsNotReadyLeavesTheBarOpenAndSendsNoClose() {
        let (m, r) = bar(); r.approveResult = false   // ApprovalCenter says arming / expired / gone
        pick(m, "needs:sA"); arm()
        m.handle(.commandReturn)
        #expect(r.cmds == [.approve(approvalID: "pa-sA")], "no close: a swallowed press must not look like an approval")
    }

    @Test func approveRightAfterTheHighlightMovedIsIgnored() {
        // m5.md 5: a row that lands under the highlight (re-rank) must not be approvable by an in-flight keypress
        let (m, r) = bar(); pick(m, "needs:sN"); arm(); pick(m, "needs:sA")
        m.handle(.commandReturn)
        #expect(r.cmds.isEmpty, "the freshly highlighted approvable row is still arming")
        arm(); m.handle(.commandReturn)
        #expect(r.cmds == [.approve(approvalID: "pa-sA"), .close(restoreFocus: true)])
    }

    @Test func needsYouNotApprovable() {
        var (m, r) = bar()
        pick(m, "needs:sN"); m.handle(.return)
        if case .review(let row)? = r.cmds.last { #expect(row.id == "sN") } else { Issue.record("↩ reviews") }
        (m, r) = bar(); pick(m, "needs:sN"); m.handle(.commandReturn)
        #expect(r.cmds.isEmpty, "⌘↩ is inert on a row that is not approvable: never an approve command")
        (m, r) = bar(); pick(m, "needs:sN"); m.handle(.commandBackslash)
        #expect(r.cmds == [go, .openInSplit(sessionID: "sN")])
    }

    // MARK: table: projects and sessions
    @Test func liveProject() {
        var (m, r) = bar(); pick(m, "project:p2"); m.handle(.return)
        #expect(r.cmds == [go, .selectProject("p2")])
        (m, r) = bar(); pick(m, "project:p2"); m.handle(.commandReturn)
        #expect(r.cmds == [go, .resumeLast(projectID: "p2")])
        (m, r) = bar(); pick(m, "project:p2"); m.handle(.commandBackslash)
        #expect(r.cmds.isEmpty, "⌘\\ is inert on a project")
    }

    @Test func session() {
        let q = "kyc"
        var (m, r) = bar(); m.handle(.text(q)); pick(m, "session:t1"); m.handle(.return)
        #expect(r.cmds == [go, .openSession("t1")])
        (m, r) = bar(); m.handle(.text(q)); pick(m, "session:t1"); m.handle(.commandReturn)
        #expect(r.cmds.isEmpty)
        (m, r) = bar(); m.handle(.text(q)); pick(m, "session:t1"); m.handle(.commandBackslash)
        #expect(r.cmds == [go, .openInSplit(sessionID: "t1")])
    }

    @Test func archivedProject() {
        let q = "kyc"
        var (m, r) = bar(); m.handle(.text(q)); pick(m, "project:a1"); m.handle(.return)
        #expect(r.cmds == [go, .viewArchived("a1")])
        (m, r) = bar(); m.handle(.text(q)); pick(m, "project:a1"); m.handle(.commandReturn)
        #expect(r.cmds == [go, .resumeArchived("a1")])
        (m, r) = bar(); m.handle(.text(q)); pick(m, "project:a1"); m.handle(.commandBackslash)
        #expect(r.cmds.isEmpty)
    }

    // MARK: table: actions
    @Test func addTodoWithAQueryAddsAndCloses() {
        let (m, r) = bar(ctx())
        m.handle(.text("buy milk")); #expect(m.items.last?.title == "Add todo “buy milk”")
        pick(m, m.items.last?.id ?? "")
        m.handle(.return)
        #expect(r.cmds == [.close(restoreFocus: true), .addTodo(text: "buy milk", projectID: "p1")], "the selected project, focus restored")
        #expect(!m.isTodoMode)
    }

    @Test func addTodoRowWithAnEmptyQueryEntersTodoMode() {
        let (m, r) = bar(ctx())
        pick(m, "action:addTodo"); m.handle(.return)
        #expect(m.isTodoMode && r.cmds.isEmpty && m.placeholder == "What needs doing?")
    }

    @Test func commandReturnOnAddTodoKeepsTheBarOpen() {
        let (m, r) = bar(ctx())
        m.handle(.text("buy milk")); pick(m, m.items.last?.id ?? "")
        m.handle(.commandReturn)
        #expect(r.cmds == [.addTodo(text: "buy milk", projectID: "p1")], "added, not closed")
        #expect(m.isTodoMode && m.query == "", "todo mode with an empty field")
        let (m2, r2) = bar(ctx())
        pick(m2, "action:addTodo"); m2.handle(.commandReturn)
        #expect(m2.isTodoMode && r2.cmds.isEmpty, "empty query: just enters todo mode")
    }

    @Test func jumpToProjectEntersJumpScope() {
        var (m, r) = bar(ctx()); pick(m, "action:jumpToProject"); m.handle(.return)
        #expect(m.scope == .jump && r.cmds.isEmpty && m.results.sectionOrder == [.jump])
        #expect(m.items.map(\.id) == ["project:p1", "project:p2", "project:p3", "project:p4"] && m.placeholder == "Jump to a project")
        (m, r) = bar(ctx()); pick(m, "action:jumpToProject"); m.handle(.commandReturn)
        #expect(m.scope == .all && r.cmds.isEmpty)
        // esc in jump scope with an empty query closes (nothing to clear)
        (m, r) = bar(ctx()); pick(m, "action:jumpToProject"); m.handle(.return); m.handle(.escape)
        #expect(r.cmds == [.close(restoreFocus: true)])
    }

    @Test func newProject() {
        var (m, r) = bar(ctx()); pick(m, "action:newProject"); m.handle(.return)
        #expect(r.cmds == [go, .newProject(pickRepo: false)])
        (m, r) = bar(ctx()); pick(m, "action:newProject"); m.handle(.commandReturn)
        #expect(r.cmds == [go, .newProject(pickRepo: true)])
        (m, r) = bar(ctx()); pick(m, "action:newProject"); m.handle(.commandBackslash)
        #expect(r.cmds.isEmpty)
    }

    @Test func newSessionStartsTheDefaultAgent() {
        var (m, r) = bar(ctx()); pick(m, "action:newSession"); m.handle(.return)
        #expect(r.cmds == [go, .startSession(agent: .claude, bypass: false)], "first installed in picker order: Claude Code")
        (m, r) = bar(ctx()); pick(m, "action:newSession"); arm(); m.handle(.commandReturn)
        #expect(r.cmds == [go, .startSession(agent: .claude, bypass: true)])
        (m, r) = bar(ctx(agents: [pi, codex])); pick(m, "action:newSession"); m.handle(.return)
        #expect(r.cmds == [go, .startSession(agent: .pi, bypass: false)], "the default is the first agent offered")
        (m, r) = bar(ctx()); pick(m, "action:newSession"); m.handle(.commandBackslash)
        #expect(r.cmds.isEmpty)
    }

    @Test func bypassIsInertWhenUnsupportedAndNeverDowngrades() {
        let (m, r) = bar(ctx(agents: [pi, claude])); pick(m, "action:newSession"); arm()
        m.handle(.commandReturn)
        #expect(r.cmds.isEmpty, "⌘↩ must not silently start a normal session")
        let row = m.highlighted
        #expect(row?.hints.contains { $0.keys == "⌘↩" } == false, "and its hint is hidden")
        let (m2, r2) = bar(ctx()); m2.handle(.text("pi"))
        pick(m2, m2.items.first { $0.agent == .pi && $0.title.hasSuffix("Pi") }?.id ?? "")
        arm(); m2.handle(.commandReturn)
        #expect(r2.cmds.isEmpty, "Pi has no bypass")
        m2.handle(.return)
        #expect(r2.cmds == [go, .startSession(agent: .pi, bypass: false)], "two keystrokes and one ↩ for a named agent")
    }

    @Test func typingAnAgentNameStartsThatAgent() {
        let (m, r) = bar(ctx())
        m.handle(.text("codex"))
        pick(m, m.items.first { $0.title == "New session in One · Codex" }?.id ?? "")
        m.handle(.return)
        #expect(r.cmds == [go, .startSession(agent: .codex, bypass: false)])
    }

    @Test func disabledRowsAreInert() {
        let (m, r) = bar(ctx(agents: nil)); pick(m, "action:newSession")
        m.handle(.return); m.handle(.commandReturn)
        #expect(r.cmds.isEmpty)
        let (m2, r2) = bar(ctx(canCreate: false)); pick(m2, "action:newProject"); m2.handle(.return)
        #expect(r2.cmds.isEmpty)
    }

    @Test func archiveOpenArchiveHooksAndRules() {
        let c = ctx(archived: [proj("a1", "Old", archived: true)])
        func fire(_ q: String, _ id: String, _ key: CommandBarKey) -> [CommandBarCommand] {
            let (m, r) = bar(c); m.handle(.text(q)); pick(m, id); m.handle(key); return r.cmds
        }
        #expect(fire("archive", "action:archiveProject", .return) == [go, .archiveProject("p1")])
        #expect(fire("archive", "action:archiveProject", .commandReturn).isEmpty)
        #expect(fire("archive", "action:openArchive", .return) == [go, .openArchive])
        #expect(fire("archive", "action:openArchive", .commandReturn).isEmpty)
        #expect(fire("hooks", "action:setUpHooks", .return) == [go, .setUpHooks])
        #expect(fire("hooks", "action:setUpHooks", .commandReturn).isEmpty)
        #expect(fire("rules", "action:manageApprovalRules", .return) == [go, .manageApprovalRules])
        #expect(fire("rules", "action:manageApprovalRules", .commandBackslash).isEmpty)
    }

    @Test func tabIsInertInTheList() {
        let (m, r) = bar(); let before = (m.query, m.highlightedID, m.scope)
        m.handle(.tab); m.handle(.backtab)
        #expect(r.cmds.isEmpty && m.query == before.0 && m.highlightedID == before.1 && m.scope == before.2 && !m.isTodoMode)
    }

    @Test func moreRowExpandsInPlace() {
        let rows = (1...6).map { needsRow("s\($0)", project: "q\($0)", pname: "Q\($0)", since: 100 - $0) }
        let (m, r) = bar(ctx(live: (1...6).map { proj("q\($0)", "Q\($0)") }, needs: rows))
        #expect(m.items.contains { $0.id == "more:needsYou" })
        pick(m, "more:needsYou"); m.handle(.return)
        #expect(!m.items.contains { $0.id == "more:needsYou" } && m.items.filter { $0.id.hasPrefix("needs:") }.count == 6)
        #expect(r.cmds.isEmpty, "expanding does not close the bar")
        #expect(m.highlightedID.map { $0.hasPrefix("needs:") } == true)
    }

    // MARK: esc layering
    @Test func escClearsQueryThenClosesWithFocusRestored() {
        let (m, r) = bar()
        m.handle(.text("kyc"))
        m.handle(.escape); #expect(m.query == "" && r.cmds.isEmpty, "first esc clears")
        m.handle(.escape); #expect(r.cmds == [.close(restoreFocus: true)], "second esc closes")
    }

    @Test func escInTodoModeGoesBackToTheListNotClosed() {
        let (m, r) = bar(ctx())
        pick(m, "action:addTodo"); m.handle(.return); m.handle(.text("draft"))
        #expect(m.isTodoMode)
        m.handle(.escape)
        #expect(!m.isTodoMode && m.query == "" && r.cmds.isEmpty && m.scope == .all && !m.items.isEmpty)
        m.handle(.escape); #expect(r.cmds == [.close(restoreFocus: true)])
    }

    // MARK: todo mode
    @Test func todoChipDefaultsToSelectedThenCyclesThroughOthersThenNoProject() {
        let (m, _) = bar(ctx())
        pick(m, "action:addTodo"); m.handle(.return)
        #expect(m.todoChip == "in One", "default: the selected project")
        let seen = (0..<5).map { _ -> String? in let c = m.todoChip; m.handle(.tab); return c }
        #expect(seen == ["in One", "in Two", "in Three", "in Four", "No project"], "selected, others by recency, then No project")
        #expect(m.todoChip == "in One", "wraps")
        m.handle(.backtab); #expect(m.todoChip == "No project", "⇧Tab goes backwards")
        m.handle(.backtab); #expect(m.todoChip == "in Four")
    }

    @Test func todoModeWithoutASelectedProjectDefaultsToNoProject() {
        let (m, _) = bar(ctx(selected: nil))
        pick(m, "action:addTodo"); m.handle(.return)
        #expect(m.todoChip == "No project")
    }

    @Test func todoSaveFlows() {
        var (m, r) = bar(ctx()); pick(m, "action:addTodo"); m.handle(.return)
        m.handle(.text("ship it")); m.handle(.tab); m.handle(.return)
        #expect(r.cmds == [.close(restoreFocus: true), .addTodo(text: "ship it", projectID: "p2")], "↩ saves into the chip's project and closes with focus restored")
        (m, r) = bar(ctx()); pick(m, "action:addTodo"); m.handle(.return)
        m.handle(.backtab); m.handle(.text("loose")); m.handle(.return)
        #expect(r.cmds == [.close(restoreFocus: true), .addTodo(text: "loose", projectID: nil)], "No project")
        (m, r) = bar(ctx()); pick(m, "action:addTodo"); m.handle(.return)
        m.handle(.text("one")); m.handle(.commandReturn); m.handle(.text("two")); m.handle(.commandReturn)
        #expect(r.cmds == [.addTodo(text: "one", projectID: "p1"), .addTodo(text: "two", projectID: "p1")] && m.isTodoMode && m.query == "", "⌘↩ adds another and stays")
    }

    @Test func blankTodoIsIgnored() {
        let (m, r) = bar(ctx()); pick(m, "action:addTodo"); m.handle(.return)
        m.handle(.return); m.handle(.commandReturn)
        m.handle(.text("   ")); m.handle(.return); m.handle(.commandReturn)
        #expect(r.cmds.isEmpty && m.isTodoMode)
    }

    @Test func todoModeKeysThatAreInert() {
        let (m, r) = bar(ctx()); pick(m, "action:addTodo"); m.handle(.return)
        m.handle(.text("x"))
        m.handle(.up); m.handle(.down); m.handle(.commandBackslash)
        #expect(r.cmds.isEmpty && m.query == "x" && m.isTodoMode)
    }

    // MARK: open / click
    @Test func openResetsEverything() {
        let (m, _) = bar(ctx())
        m.handle(.text("zz")); pick(m, m.items.last?.id ?? ""); m.handle(.return)
        m.open()
        #expect(m.query == "" && m.scope == .all && !m.isTodoMode && m.highlightedID == m.items.first?.id)
        let tick = m.focusTick; m.open(); #expect(m.focusTick == tick + 1, "every open re-focuses the field")
    }

    @Test func clickHighlightsAndRunsThePrimaryAction() {
        let (m, r) = bar()
        m.click(id: "project:p2")
        #expect(r.cmds == [go, .selectProject("p2")])
    }

    @Test func placeholderCopy() {
        let (m, _) = bar(ctx())
        #expect(m.placeholder == "Jump to a project or run an action")
    }
}
