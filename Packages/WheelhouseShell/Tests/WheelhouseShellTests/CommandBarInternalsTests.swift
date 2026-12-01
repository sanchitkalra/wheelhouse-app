import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseShell

/// Small unit tests of the command bar internals (the acceptance tests are the test-engineer's).
@MainActor @Suite struct CommandBarInternalsTests {
    func s(_ q: String, _ t: String, _ sub: String? = nil) -> Int? { FuzzyMatcher.score(query: q, title: t, subtitle: sub) }

    @Test func fuzzyRelations() throws {
        #expect(try #require(s("kyc", "KYC retry")) > #require(s("kyc", "Bio-KYC retry")))      // prefix > boundary
        #expect(try #require(s("kyc", "Bio-KYC retry")) > #require(s("kyc", "Backkycx")))       // boundary > mid-word
        print("SCORES", s("kyc", "Bio-KYC retry flow") ?? -1, s("kyc", "Backfill dead-lettered KYC callbacks") ?? -1)
        #expect(try #require(s("kyc", "Bio-KYC retry flow")) > #require(s("kyc", "Backfill dead-lettered KYC callbacks")))
        #expect(s("cafe", "Café") != nil && s("CAFE", "café") != nil)                           // folding
        #expect(s("retry bio", "Bio-KYC retry flow") != nil && s("retry zzz", "Bio-KYC retry flow") == nil)   // AND, any order
        #expect(try #require(s("kyc", "Bio-KYC")) > #require(s("kyc", "x", "Bio-KYC")))          // subtitle: half weight
        #expect(s("kyc", "Fix flaky OTP callback") != nil)                                       // scattered junk may match...
        #expect(try #require(s("kyc", "Fix flaky OTP callback")) < #require(s("kyc", "Backfill dead-lettered KYC callbacks")))   // ...but ranks last
    }

    func ctx(selected: Bool = true) -> CommandBarContext {
        let live = (0..<3).map { IndexedProject(id: "p\($0)", name: "Project \($0)", repoName: "pay", lastActiveAt: 100 - $0) }
        return CommandBarContext(live: live, archived: [IndexedProject(id: "a1", name: "Old thing", repoName: "pay", archived: true)],
                                 selected: selected ? live[0] : nil, agents: [PickerAgent(id: .claude, name: "Claude Code", path: "/c", supportsBypass: true, bypassNote: "")], now: 200)
    }

    @Test func engineSectionsAndFallback() {
        let empty = CommandBarEngine.results(query: "", scope: .all, context: ctx())
        #expect(empty.sections.map(\.0) == [.actions, .recent])
        #expect(empty.sections[1].1.map(\.id) == ["project:p1", "project:p2"])   // excludes the selected one
        let typed = CommandBarEngine.results(query: "zzqq", scope: .all, context: ctx())
        #expect(typed.items.last?.title == "Add todo “zzqq”" && typed.sections.count == 1)
        #expect(!CommandBarEngine.results(query: "watcher", scope: .all, context: ctx()).items.contains { $0.id.lowercased().contains("watcher") })
    }

    @Test func modelKeys() {
        let m = CommandBarModel(context: ctx()); m.open()
        var seen: [CommandBarCommand] = []
        m.onCommand = { seen.append($0); return true }
        m.handle(.text("old")); #expect(m.highlighted?.id == "project:a1")
        m.handle(.escape); #expect(m.query == "")                       // esc clears first
        m.handle(.commandReturn)                                          // addTodo row is first: empty query -> todo mode
        #expect(m.isTodoMode && m.todoChip == "in Project 0")
        m.handle(.text("x")); m.handle(.tab); #expect(m.todoChip == "in Project 1")
        m.handle(.return)
        #expect(seen == [.close(restoreFocus: true), .addTodo(text: "x", projectID: "p1")])
    }

    @Test func toggleAndModalGuard() throws {
        let e = try ShellEnv(); let p = FakeCommandBarPresenter(); e.model.commandBarPresenter = p
        e.model.hooksSheetOpen = true; e.model.openCommandBar(); #expect(!p.isVisible)
        e.model.hooksSheetOpen = false; e.model.openCommandBar(); #expect(p.isVisible && e.model.commandBarOpen)
        e.model.openCommandBar(); #expect(!p.isVisible && p.dismissals == [true])
    }

    @Test func rankingBudget() {
        let live = (0..<300).map { IndexedProject(id: "l\($0)", name: "Live project number \($0) callbacks", repoName: "payments-service", lastActiveAt: $0) }
        let archived = (0..<5000).map { IndexedProject(id: "a\($0)", name: "Archived Bio-KYC retry flow \($0)", repoName: "mobile-app", archived: true) }
        let sessions = (0..<1500).map { IndexedSession(id: "s\($0)", projectId: "l1", projectName: "Live", title: "Fix flaky OTP callback \($0)") }
        let c = CommandBarContext(live: live, archived: archived, sessions: sessions, now: 1000)
        let t0 = ContinuousClock.now
        _ = CommandBarEngine.results(query: "kyc cb", scope: .all, context: c)
        let ms = (ContinuousClock.now - t0) / .milliseconds(1)
        print("ranking ms:", ms)
        #expect(ms < 250)   // debug build; the 16 ms budget is asserted in release by the acceptance test
    }
}
