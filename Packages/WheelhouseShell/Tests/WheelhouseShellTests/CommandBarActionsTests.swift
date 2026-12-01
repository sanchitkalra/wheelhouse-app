import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseShell

// docs/contracts/m5.md section 6: availability table (visible / enabled / in the empty-query list).

@MainActor @Suite struct CommandBarActionsTests {
    func item(_ id: CommandBarActionID, _ c: CommandBarContext, typed: String? = nil) -> CommandBarItem? {
        run(typed ?? "", c).items.first { if case .action(let a) = $0.kind { a == id } else { false } }
    }
    let all = CommandBarActionID.allCases
    /// A query that makes every action eligible by its label.
    static let typedFor: [CommandBarActionID: String] = [.addTodo: "todo", .jumpToProject: "jump", .newProject: "new project", .newSession: "session",
                                                         .archiveProject: "archive", .openArchive: "open archive", .setUpHooks: "hooks", .manageApprovalRules: "rules"]

    @Test func addTodoAlwaysVisibleEnabledAndListed() {
        for c in [ctx(), ctx(live: [], selected: nil), ctx(agents: nil, block: "x")] {
            let i = item(.addTodo, c)
            #expect(i != nil && i?.enabled == true)
        }
    }

    @Test func jumpToProjectNeedsAnyLiveProject() {
        #expect(item(.jumpToProject, ctx())?.enabled == true)
        #expect(item(.jumpToProject, ctx(live: [], selected: nil)) == nil)
        #expect(item(.jumpToProject, ctx(live: [], archived: [proj("a", "A", archived: true)], selected: nil)) == nil, "archived only: nothing live to jump to")
        #expect(item(.jumpToProject, ctx(live: [proj("p", "P")], selected: nil)) != nil)
    }

    @Test func newProjectEnabledOnlyWithAProjectService() {
        #expect(item(.newProject, ctx())?.enabled == true)
        let off = item(.newProject, ctx(canCreate: false))
        #expect(off != nil && off?.enabled == false && off?.hints.isEmpty == true, "shown disabled, not hidden")
        #expect(item(.newProject, ctx(live: [], selected: nil)) != nil, "visible even with no projects")
    }

    @Test func newSessionRequiresASelectedLiveProject() {
        #expect(item(.newSession, ctx())?.enabled == true)
        #expect(item(.newSession, ctx(selected: nil)) == nil, "no live project selected: not shown")
        #expect(item(.newSession, ctx(live: [], selected: nil)) == nil)
    }

    @Test func newSessionDisabledReasons() {
        let looking = item(.newSession, ctx(agents: nil))
        #expect(looking?.enabled == false && looking?.disabledReason == "Looking for installed agents…")
        let none = item(.newSession, ctx(agents: []))
        #expect(none?.enabled == false && none?.disabledReason == "No agents found")
        let archived = item(.newSession, ctx(block: "Resume the project first"))
        #expect(archived?.enabled == false && archived?.disabledReason == "Resume the project first")
        let unsafe = item(.newSession, ctx(block: "Fix the project folder first"))
        #expect(unsafe?.enabled == false && unsafe?.disabledReason == "Fix the project folder first")
        let noMgr = item(.newSession, ctx(block: "Sessions are unavailable"))
        #expect(noMgr?.enabled == false && noMgr?.hints.isEmpty == true, "a disabled row offers no key hints")
        #expect(item(.newSession, ctx())?.disabledReason == nil)
        // the block reason wins over agent detection state
        #expect(item(.newSession, ctx(agents: nil, block: "Resume the project first"))?.disabledReason == "Resume the project first")
    }

    @Test func archiveProjectOnlyWhenTypedAndALiveProjectIsSelected() {
        #expect(item(.archiveProject, ctx()) == nil, "not in the empty-query list")
        #expect(item(.archiveProject, ctx(), typed: "archive")?.enabled == true)
        #expect(item(.archiveProject, ctx(selected: nil), typed: "archive") == nil, "hidden without a selected live project")
        #expect(item(.archiveProject, ctx(live: [], selected: nil), typed: "archive") == nil)
    }

    @Test func openArchiveOnlyWhenTypedAndSomethingIsArchived() {
        let withArch = ctx(archived: [proj("a", "Old", archived: true)])
        #expect(item(.openArchive, withArch) == nil, "not in the empty list")
        #expect(item(.openArchive, withArch, typed: "archive")?.enabled == true)
        #expect(item(.openArchive, ctx(), typed: "archive") == nil, "nothing archived: hidden")
    }

    @Test func hooksAndRulesAreAlwaysAvailableButOnlyWhenTyped() {
        for (id, q) in [(CommandBarActionID.setUpHooks, "hooks"), (.manageApprovalRules, "rules")] {
            for c in [ctx(), ctx(live: [], selected: nil), ctx(agents: nil)] {
                #expect(item(id, c) == nil, "\(id) not in the empty list")
                #expect(item(id, c, typed: q)?.enabled == true)
            }
        }
        // the action keywords from the contract find them
        for q in ["install", "verify", "allowlist", "permissions", "approve"] {
            let hit = run(q, ctx()).items.contains { i in
                if case .action(let a) = i.kind { return a == .setUpHooks || a == .manageApprovalRules }
                return false
            }
            #expect(hit, Comment(rawValue: q))
        }
    }

    @Test func emptyQueryListsExactlyTheFourEverydayActions() {
        #expect(run(ctx()).section(.actions).map(\.id) == ["action:addTodo", "action:jumpToProject", "action:newProject", "action:newSession"])
        #expect(run(ctx(selected: nil)).section(.actions).map(\.id) == ["action:addTodo", "action:jumpToProject", "action:newProject"])
    }

    @Test func actionKeywordsFindActions() {
        let c = ctx(archived: [proj("a", "Old", archived: true)])
        let kw: [(String, CommandBarActionID)] = [("task", .addTodo), ("capture", .addTodo), ("switch", .jumpToProject), ("repo", .newProject), ("worktree", .newProject),
                                                 ("start", .newSession), ("history", .openArchive), ("archived", .openArchive)]
        for (q, id) in kw { #expect(item(id, c, typed: q) != nil, "`\(q)` finds \(id)") }
    }
}
