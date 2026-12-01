import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseShell

// docs/contracts/m5.md 2.3-2.5: sections, caps, copy, ordering. Pure.

@MainActor @Suite struct CommandBarEngineTests {
    // MARK: empty query
    @Test func emptyQuerySectionsAndActions() {
        let r = run(ctx())
        #expect(r.sectionOrder == [.actions, .recent], "no needs-you rows: no Needs you section; Jump hidden")
        #expect(r.section(.actions).map(\.id) == ["action:addTodo", "action:jumpToProject", "action:newProject", "action:newSession"])
        #expect(!r.items.contains { $0.id == "action:archiveProject" || $0.id == "action:openArchive" || $0.id == "action:setUpHooks" || $0.id == "action:manageApprovalRules" },
                "rare actions only when typed")
        #expect(r.section(.jump).isEmpty)
    }

    @Test func recentIsTwoLiveProjectsByRecencyExcludingSelectedAndNeedsYou() {
        let c = ctx(needs: [needsRow("s9", project: "p2", pname: "Two")])
        #expect(run(c).section(.recent).map(\.id) == ["project:p3", "project:p4"], "p1 is selected, p2 is in Needs you")
        #expect(run(ctx()).section(.recent).map(\.id) == ["project:p2", "project:p3"], "by lastActiveAt desc, max 2, selected excluded")
        #expect(run(ctx(selected: nil)).section(.recent).map(\.id) == ["project:p1", "project:p2"])
        #expect(run(ctx(live: [proj("p1", "Only")], selected: 0)).section(.recent).isEmpty)
    }

    @Test func needsYouCapsAtFourThenMoreRowExpandsInPlace() throws {
        let rows = (1...6).map { needsRow("s\($0)", project: "p\($0)", pname: "P\($0)", since: 100 - $0) }
        let c = ctx(live: (1...6).map { proj("p\($0)", "P\($0)") }, needs: rows)
        let r = run(c)
        #expect(r.sectionOrder.first == .needsYou)
        let n = r.section(.needsYou)
        #expect(n.count == 5 && n.prefix(4).allSatisfy { if case .needsYou = $0.kind { true } else { false } })
        let more = try #require(n.last)
        #expect(more.id == "more:needsYou" && more.kind == .more(.needsYou, hidden: 2) && more.title == "+2 more")
        #expect(run(c, expanded: [.needsYou]).section(.needsYou).count == 6)
        #expect(run(ctx(live: (1...4).map { proj("p\($0)", "P\($0)") }, needs: Array(rows.prefix(4)))).section(.needsYou).count == 4, "exactly 4: no +N row")
    }

    @Test func needsYouRowAnatomy() throws {
        let r = run(ctx(needs: [needsRow("s1", approvable: true), needsRow("s2", title: "Claude Code 2", approvable: false, since: 50)]))
        let a = try #require(r.section(.needsYou).first { $0.id == "needs:s1" }), n = try #require(r.section(.needsYou).first { $0.id == "needs:s2" })
        #expect(a.title == "One" && a.subtitle == "Claude Code 1 · Bash")
        #expect(a.badge == "allowlisted" && a.hints == [KeyHintSpec("⌘↩", "approve"), KeyHintSpec("↩", "review")])
        #expect(n.badge == nil && n.hints == [KeyHintSpec("↩", "review")], "non-approvable: no approve hint")
        #expect(n.subtitle == "Claude Code 2 · Bash")
    }

    // MARK: ids and copy
    @Test func idsAreStableAcrossReRanking() {
        let c = ctx(archived: [proj("a1", "Old kyc", archived: true)], sessions: [sess("t1", "Fix kyc")], needs: [needsRow("s1")])
        let ids = Set(run("kyc", c).items.map(\.id))
        #expect(ids.isSuperset(of: ["project:a1", "session:t1"]))
        for q in ["", "k", "ky", "kyc"] {
            for i in run(q, c).items { #expect(i.id.hasPrefix("needs:") || i.id.hasPrefix("action:") || i.id.hasPrefix("project:") || i.id.hasPrefix("session:") || i.id.hasPrefix("more:")) }
        }
        #expect(run("kyc", c).items.first { $0.id == "project:a1" }?.id == run("ky", c).items.first { $0.id == "project:a1" }?.id)
    }

    @Test func actionRowCopy() throws {
        let c = ctx(archived: (0..<442).map { proj("a\($0)", "Old \($0)", archived: true) }, agents: [claude, codex, pi])
        let live = c.live
        let all = run("a", c).items   // typed so every action is eligible
        func row(_ id: String) -> CommandBarItem? { all.first { $0.id == id } ?? run("", c).items.first { $0.id == id } }
        #expect(row("action:addTodo")?.title == "Add todo")
        #expect(row("action:jumpToProject")?.title == "Jump to project" && row("action:jumpToProject")?.trailing == "\(live.count) live · 442 archived")
        #expect(row("action:newProject")?.title == "New project" && row("action:newProject")?.subtitle == "in payments-service")
        #expect(row("action:newSession")?.title == "New session in One" && row("action:newSession")?.trailing == "Claude Code · Codex · Pi")
        #expect(run("archive", c).items.first { $0.id == "action:archiveProject" }?.title == "Archive One")
        #expect(run("archive", c).items.first { $0.id == "action:openArchive" }?.title == "Open archive")
        #expect(run("archive", c).items.first { $0.id == "action:openArchive" }?.trailing == "442 archived")
        #expect(run("hooks", c).items.first { $0.id == "action:setUpHooks" }?.title == "Set up hooks")
        #expect(run("rules", c).items.first { $0.id == "action:manageApprovalRules" }?.title == "Manage approval rules")
        // only installed agents in the trailing list
        #expect(run(ctx(agents: [claude])).section(.actions).first { $0.id == "action:newSession" }?.trailing == "Claude Code")
    }

    @Test func archivedProjectRowsAreBadgedAndSessionsOfArchivedAreNotIndexedByTheEngine() throws {
        let c = ctx(archived: [proj("a1", "Archived kyc flow", archived: true)])
        let r = run("kyc", c)
        let a = try #require(r.items.first { $0.id == "project:a1" })
        #expect(a.badge == "Archived")
        if case .project(let p) = a.kind { #expect(p.archived) } else { Issue.record("archived project row expected") }
        #expect(a.hints.map(\.keys) == ["↩", "⌘↩"])
        // live project rows have no badge
        #expect(run("one", c).items.first { $0.id == "project:p1" }?.badge == nil)
        #expect(!r.items.contains { if case .session = $0.kind { true } else { false } })
    }

    // MARK: typed queries
    @Test func addTodoFallbackIsAlwaysLastWithAQuery() {
        for q in ["zzqq", "one", "todo", "new project", "hooks"] {
            let r = run(q, ctx(sessions: [sess("t1", "one thing")], needs: [needsRow("s1")]))
            let last = r.sections.last?.1.last
            #expect(last?.title == "Add todo “\(q)”", "query \(q)")
            #expect(r.sectionOrder.contains(.actions) && !r.isEmpty)
        }
        #expect(run("  zz  ", ctx()).items.last?.title == "Add todo “zz”", "the query is trimmed")
    }

    @Test func newSessionRowIsReplacedByTheNamedAgentsRow() {
        let c = ctx()
        let codexRows = run("codex", c).section(.actions).filter { if case .action(.newSession) = $0.kind { true } else { false } }
        #expect(codexRows.count == 1 && codexRows[0].title == "New session in One · Codex" && codexRows[0].agent == .codex)
        #expect(!codexRows.contains { $0.title == "New session in One" })
        let piRows = run("pi", c).section(.actions).filter { if case .action(.newSession) = $0.kind { true } else { false } }
        #expect(piRows.map(\.title) == ["New session in One · Pi"])
        // an agent that is not installed is not offered
        let only = run("codex", ctx(agents: [claude])).section(.actions).filter { if case .action(.newSession) = $0.kind { true } else { false } }
        #expect(only.count <= 1 && !only.contains { $0.title.hasSuffix("Codex") })
        // a plain query keeps the single default row
        let plain = run("session", c).section(.actions).filter { if case .action(.newSession) = $0.kind { true } else { false } }
        #expect(plain.map(\.title) == ["New session in One"])
    }

    @Test func createWatcherCannotExist() {
        #expect(!CommandBarActionID.allCases.map(\.rawValue).contains { $0.lowercased().contains("watcher") })
        #expect(CommandBarActionID.allCases.count == 8)
        for q in ["watcher", "create watcher", "watch"] {
            #expect(!run(q, ctx()).items.contains { $0.id.lowercased().contains("watch") || ($0.title.lowercased().contains("watcher") && !$0.title.hasPrefix("Add todo")) })
        }
    }

    @Test func emptyCopyInJumpScope() {
        let r = run("zzzz", ctx(), scope: .jump)
        #expect(r.isEmpty, "no matches in scope .jump: the view shows `No matches for “zzzz”`")
        #expect(SourceFiles.text("CommandBar/CommandBarView.swift").contains("No matches for “"))
        #expect(!run("zzzz", ctx()).isEmpty, "scope .all: the Add todo fallback means the list is never empty")
        #expect(SourceFiles.text("CommandBar/CommandBarView.swift").contains("Jump to a project or run an action") || SourceFiles.text("CommandBar/CommandBarModel.swift").contains("Jump to a project or run an action"))
    }

    // MARK: Jump
    @Test func jumpTopEightThenMoreExpandsToThirty() throws {
        let live = (0..<50).map { proj("p\($0)", "Callback project \($0)", active: 1000 - $0) }
        let c = ctx(live: live)
        let jump = run("callback", c).section(.jump)
        #expect(jump.count == 9 && jump.last?.kind == .more(.jump, hidden: 42) && jump.last?.id == "more:jump")
        #expect(run("callback", c, expanded: [.jump]).section(.jump).count == 31, "30 + a remaining +N row")
        #expect(run("callback", ctx(live: Array(live.prefix(8)))).section(.jump).count == 8)
    }

    @Test func jumpScopeShowsAllLiveProjectsInRecencyOrder() {
        let r = run("", ctx(), scope: .jump)
        #expect(r.sectionOrder == [.jump] && r.section(.jump).map(\.id) == ["project:p1", "project:p2", "project:p3", "project:p4"])
        let big = ctx(live: (0..<40).map { proj("p\($0)", "P\($0)", active: $0) }, archived: [proj("a", "Arch", archived: true)])
        #expect(run("", big, scope: .jump).section(.jump).count == 40, "no cap, live projects only")
    }

    @Test func jumpKindBiasLiveThenSessionThenArchived() {
        let c = ctx(live: [proj("p1", "Retry flow", active: 1)], archived: [proj("a1", "Retry flow", active: 999, archived: true)],
                    sessions: [sess("t1", "Retry flow", active: 500)])
        #expect(run("retry flow", c).section(.jump).map(\.id) == ["project:p1", "session:t1", "project:a1"], "bias +30 live, +10 session, +0 archived beats recency")
    }

    // MARK: section order with a query
    @Test func needsYouFirstWhenItMatchesThenByBestScore() {
        let c = ctx(archived: [proj("a1", "Todo helper", archived: true)], needs: [needsRow("s1", project: "p1", pname: "One")])
        let r = run("one", c)
        #expect(r.sectionOrder.first == .needsYou, "attention is primary")
        // no needs-you match: the remaining sections order by their best item's score
        let r2 = run("jump", ctx(live: [proj("p1", "Jumping jacks")], needs: [needsRow("s1", pname: "Zzz")]))
        #expect(!r2.sectionOrder.contains(.needsYou))
        #expect(r2.sectionOrder == [.actions, .jump] || r2.sectionOrder == [.jump, .actions])
        let strongJump = run("alpha", ctx(live: [proj("p1", "Alpha")], selected: nil))
        #expect(strongJump.sectionOrder.first == .jump, "an exact project name outranks the Add todo fallback")
        // ties keep the canonical order: needsYou, actions, jump
        #expect(run("zzqq", ctx()).sectionOrder == [.actions])
    }

    @Test func recentIsHiddenWithAQuery() {
        #expect(!run("o", ctx()).sectionOrder.contains(.recent))
    }

    // MARK: ordering inside a section
    @Test func tieBreakScoreRecencyShorterTitleCaseInsensitiveThenId() {
        func order(_ projects: [IndexedProject]) -> [String] { run("pay", ctx(live: projects, selected: nil)).section(.jump).map(\.id) }
        // equal score: recency desc
        #expect(order([proj("a", "Payments", active: 1), proj("b", "Payments", active: 3), proj("c", "Payments", active: 2)]) == ["project:b", "project:c", "project:a"])
        // equal score + recency: shorter title first
        #expect(order([proj("a", "Payments", active: 5), proj("b", "Payroll", active: 5)]) == ["project:b", "project:a"])
        // equal length: title case-insensitive ascending
        #expect(order([proj("a", "Payroll", active: 5), proj("b", "Payment", active: 5)]) == ["project:b", "project:a"])
        #expect(order([proj("a", "PAYROLL", active: 5), proj("b", "payment", active: 5)]) == ["project:b", "project:a"])
        // all equal: id ascending
        #expect(order([proj("z", "Payment", active: 5), proj("m", "Payment", active: 5), proj("c", "Payment", active: 5)]) == ["project:c", "project:m", "project:z"])
        // score first: a better match beats a more recent one
        #expect(order([proj("a", "Pay", active: 1), proj("b", "Payments", active: 9)]).first == "project:a")
    }

    @Test func kycRanksNearerTheStartFirst() {
        let c = ctx(live: [proj("p1", "Backfill dead-lettered KYC callbacks", active: 999), proj("p2", "Bio-KYC retry flow", active: 1)], selected: nil)
        #expect(run("kyc", c).section(.jump).map(\.id) == ["project:p2", "project:p1"])
    }

    @Test func multiTokenQueriesAndWhitespace() {
        let c = ctx(live: [proj("p1", "Bio-KYC retry flow"), proj("p2", "Bio onboarding")], selected: nil)
        #expect(run("retry bio", c).section(.jump).map(\.id) == ["project:p1"])
        #expect(run("  bio   kyc ", c).section(.jump).map(\.id) == ["project:p1"])
        #expect(run("   ", c).sectionOrder == run("", c).sectionOrder, "a blank query is an empty query")
    }

    @Test func projectMatchesViaRepoNameAtHalfWeight() {
        let c = ctx(live: [proj("p1", "Zeta", repo: "mobile-app"), proj("p2", "Mobile things", repo: "x")], selected: nil)
        let ids = run("mobile", c).section(.jump).map(\.id)
        #expect(ids == ["project:p2", "project:p1"], "title match beats a repo-name (subtitle) match")
    }

    // MARK: performance budget (contract: 5,000 archived + 300 live + 1,500 sessions per keystroke in < 16 ms)
    @Test func rankingBudget() {
        let live = (0..<300).map { proj("l\($0)", "Live project number \($0) callbacks", active: $0) }
        let archived = (0..<5000).map { proj("a\($0)", "Archived Bio-KYC retry flow \($0)", repo: "mobile-app", archived: true) }
        let sessions = (0..<1500).map { sess("s\($0)", "Fix flaky OTP callback \($0)", project: "l1") }
        let c = CommandBarContext(live: live, archived: archived, sessions: sessions, now: 1000)
        _ = CommandBarEngine.results(query: "kyc cb", scope: .all, context: c)   // warm-up
        var best = Double.infinity
        for q in ["kyc cb", "ret", "flaky otp", "live 12"] {
            for _ in 0..<5 {
                let t = ContinuousClock.now
                _ = CommandBarEngine.results(query: q, scope: .all, context: c)
                best = min(best, (ContinuousClock.now - t) / .milliseconds(1))
            }
        }
        print("ranking best-of ms:", best)
        #expect(best < 16, "ranking took \(best) ms (budget 16 ms; a debug build is slower, run `swift test -c release` to separate build config from algorithm)")
    }
}
