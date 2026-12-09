import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseShell

// docs/contracts/mt.md section 6 (command bar, D). Pure engine/model tests with the shared fixtures in M5Support.swift.

@MainActor @Suite struct ThrowawayCommandBarTests {
    func isTW(_ i: CommandBarItem) -> Bool { if case .action(.newThrowawaySession) = i.kind { true } else { false } }
    func twRows(_ q: String, _ c: CommandBarContext = ctx()) -> [CommandBarItem] { run(q, c).items.filter(isTW) }
    func twProj(_ id: String = "throwaway:r1", repo: String = "payments-service", active: Int = 1000) -> IndexedProject {
        var p = proj(id, "Throwaway", repo: repo, active: active); p.isThrowaway = true; return p
    }

    @Test func newThrowawayTypedOnly() {
        #expect(CommandBarActionID.allCases.contains(.newThrowawaySession) && CommandBarActionID.newThrowawaySession.rawValue == "newThrowawaySession")
        #expect(twRows("").isEmpty, "not in the empty-query list: it keeps the four everyday actions")
        let typed = twRows("throwaway")
        #expect(typed.count == 1 && typed[0].title == "New throwaway session in payments-service" && typed[0].id == "action:newThrowawaySession")
        for kw in ["scratch", "quick", "temp"] { #expect(twRows(kw).count == 1, "keyword \(kw)") }
        #expect(twRows("throwaway", ctx(selected: nil)).isEmpty, "needs a selected project (it has a repo)")
        #expect(twRows("throwaway", ctx(live: [], selected: nil)).isEmpty)
        // the everyday new-session row is not displaced
        #expect(run("session", ctx()).items.contains { if case .action(.newSession) = $0.kind { true } else { false } })
    }

    @Test func newThrowawayAgentRowReplacement() {
        let c = ctx()
        let codexRows = twRows("throwaway codex", c)
        #expect(codexRows.map(\.title) == ["New throwaway session in payments-service · Codex"])
        #expect(codexRows.first?.id == "action:newThrowawaySession.codex" && codexRows.first?.agent == .codex)
        #expect(twRows("throwaway pi", c).map(\.id) == ["action:newThrowawaySession.pi"])
        #expect(!twRows("throwaway codex", ctx(agents: [claude])).contains { $0.title.hasSuffix("Codex") }, "an agent that is not installed is not offered")
        #expect(twRows("throwaway", c).map(\.title) == ["New throwaway session in payments-service"], "a plain query keeps the single default row")
    }

    @Test func newThrowawayBypassInertWhenUnsupported() {
        func model(_ c: CommandBarContext) -> (CommandBarModel, Box) {
            let clk = TestClock(); let m = CommandBarModel(context: c, clock: { clk.now }); let b = Box()
            m.onCommand = { b.cmds.append($0); return true }
            m.open(); return (m, b)
        }
        let go = CommandBarCommand.close(restoreFocus: false)
        let (m, b) = model(ctx()); m.handle(.text("throwaway")); m.highlight(id: "action:newThrowawaySession"); m.handle(.return)
        #expect(b.cmds == [go, .startThrowaway(agent: .claude, bypass: false)], "first installed agent, normal mode")
        // ⌘↩ on a Pi row: inert (never a silent downgrade)
        let clk = TestClock(); let m2 = CommandBarModel(context: ctx(), clock: { clk.now }); let b2 = Box()
        m2.onCommand = { b2.cmds.append($0); return true }; m2.open()
        m2.handle(.text("throwaway pi")); m2.highlight(id: "action:newThrowawaySession.pi"); clk.advance(0.4)
        m2.handle(.commandReturn)
        #expect(b2.cmds.isEmpty, "Pi has no bypass")
        m2.handle(.return)
        #expect(b2.cmds == [go, .startThrowaway(agent: .pi, bypass: false)])
        // ⌘↩ on Claude: bypass, only once armed
        let clk3 = TestClock(); let m3 = CommandBarModel(context: ctx(), clock: { clk3.now }); let b3 = Box()
        m3.onCommand = { b3.cmds.append($0); return true }; m3.open()
        m3.handle(.text("throwaway claude")); m3.highlight(id: "action:newThrowawaySession.claude"); clk3.advance(0.4)
        m3.handle(.commandReturn)
        #expect(b3.cmds == [go, .startThrowaway(agent: .claude, bypass: true)])
    }
    final class Box { var cmds: [CommandBarCommand] = [] }

    @Test func newThrowawayNotBlockedBySessionBlock() {
        for block in ["Resume the project first", "Fix the project folder first"] {
            let i = twRows("throwaway", ctx(block: block)).first
            #expect(i?.enabled == true && i?.disabledReason == nil, "\(block): it does not use that project's worktree")
        }
        #expect(twRows("throwaway", ctx(agents: nil)).first?.enabled == false)
        #expect(twRows("throwaway", ctx(agents: nil)).first?.disabledReason == "Looking for installed agents…")
        #expect(twRows("throwaway", ctx(agents: [])).first?.enabled == false)
        #expect(twRows("throwaway", ctx(agents: [])).first?.disabledReason == "No agents found")
    }

    @Test func archiveHiddenForThrowaway() {
        let tw = twProj()
        let c = ctx(live: [tw, proj("p1", "One")], selected: 0)
        #expect(!run("archive", c).items.contains { if case .action(.archiveProject) = $0.kind { true } else { false } })
        // an ordinary project is still archivable
        let c2 = ctx(live: [tw, proj("p1", "One")], selected: 1)
        #expect(run("archive", c2).items.contains { if case .action(.archiveProject) = $0.kind { true } else { false } })
    }

    @Test func liveCountAndTodoChipExcludeThrowaway() {
        let live = [twProj(), proj("p1", "One"), proj("p2", "Two")]
        let c = ctx(live: live, selected: 1)
        let jump = run("jump", c).items.first { if case .action(.jumpToProject) = $0.kind { true } else { false } }
        #expect(jump?.trailing?.hasPrefix("2 live") == true, "N live counts projects, not the throwaway: \(jump?.trailing ?? "nil")")
        // todo-mode chip cycle: selected, others, then No project; never the throwaway
        let clk = TestClock(); let m = CommandBarModel(context: c, clock: { clk.now }); m.open()
        m.highlight(id: "action:addTodo"); m.handle(.return)
        let seen = (0..<4).map { _ -> String? in let x = m.todoChip; m.handle(.tab); return x }
        #expect(seen == ["in One", "in Two", "No project", "in One"], "no 'in Throwaway' stop: \(seen)")
    }

    @Test func throwawayJumpable() {
        let c = ctx(live: [twProj(), proj("p1", "One")], selected: 1)
        let jump = run("", c, scope: .jump).items
        let row = jump.first { $0.id == "project:throwaway:r1" }
        #expect(row != nil && row?.subtitle == "payments-service", "jumpable, subtitle is the repo name")
        #expect(run("throwaway", c, scope: .jump).items.contains { $0.id == "project:throwaway:r1" })
    }

    @Test func archivedProjectNamedLikeAThrowawayIsStillOrdinary() {
        // identity is the id, not the name: a user project called "Throwaway" keeps archive/jump behaviour
        let c = ctx(live: [proj("u-1", "Throwaway"), proj("p1", "One")], selected: 0)
        #expect(run("archive", c).items.contains { if case .action(.archiveProject) = $0.kind { true } else { false } })
        #expect(run("", c, scope: .jump).items.contains { $0.id == "project:u-1" })
    }
}
