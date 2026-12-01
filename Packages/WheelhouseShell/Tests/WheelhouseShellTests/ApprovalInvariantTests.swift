import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseShell

// I4 (docs/contracts/m5.md 0): the UI shows an Approve control for a session iff ApprovalCenter holds a pending approval for it.
// Inert until armed and after expiry. Exhaustive over session state x pending presence x request x running.

@MainActor @Suite struct ApprovalInvariantTests {
    let reqs: [PermissionRequestInfo?] = [nil, .init(tool: "Bash", command: "rm -rf /", at: 1), .init(tool: "Bash", command: nil, at: 1), .init(tool: "Edit", command: nil, at: 1)]

    @Test func approveControlExistsIffAPendingExists() {
        var cases = 0
        for state in SessionState.allCases {
            for running in [true, false] {
                for hasPending in [true, false] {
                    for req in reqs {
                        for timedOut in [true, false] {
                            let p = hasPending ? pending() : nil
                            let c = ApprovalBarContent.make(sessionId: "s1", running: running, waiting: state == .waiting, pending: p, request: req, timedOut: timedOut, now: t0)
                            let control = c?.approvable != nil
                            #expect(control == (hasPending && running), "state \(state) running \(running) pending \(hasPending) req \(String(describing: req)) timedOut \(timedOut)")
                            if !hasPending { #expect(c?.approvable == nil) }
                            cases += 1
                        }
                    }
                }
            }
        }
        #expect(cases == 5 * 2 * 2 * 4 * 2)
    }

    @Test func waitingWithoutAPendingShowsReviewOnly() throws {
        let c = try #require(ApprovalBarContent.make(sessionId: "s1", running: true, waiting: true, pending: nil,
                                                      request: .init(tool: "Bash", command: "rm -rf /", at: 1), timedOut: false, now: t0))
        if case .approve = c.mode { Issue.record("review only") }
        #expect(c.approvable == nil)
    }

    @Test func expiredPendingHasNoApproveControl() {
        let past = Int(t0.timeIntervalSince1970) - 1
        for state in SessionState.allCases {
            let c = ApprovalBarContent.make(sessionId: "s1", running: true, waiting: state == .waiting, pending: pending(expires: past), request: nil, timedOut: false, now: t0)
            #expect(c?.approvable == nil)
        }
    }

    @Test func modelLevelNoPendingMeansNoApprove() throws {
        let e = try ShellEnv(); let sender = FakeApprovalSender(); e.model.approvals.sender = sender
        let s1 = try e.runSession()
        for state in SessionState.allCases {
            try e.store.setSessionState(id: s1, state: state, reason: state == .waiting ? "Permission · rm -rf /" : nil, at: e.t0Int + 700)
            e.model.refresh()
            #expect(e.model.selectedPaneApproval == nil)
            #expect(e.model.approveSelectedPane() == false, "state \(state)")
            #expect(e.model.needsYouRows.allSatisfy { !$0.isApprovable })
        }
        #expect(sender.approved.isEmpty, "nothing was ever sent")
    }

    @Test func pendingForAnotherSessionGivesThisPaneNoControl() throws {
        let e = try ShellEnv(); let sender = FakeApprovalSender(); e.model.approvals.sender = sender
        let s1 = try e.runSession(), s2 = try e.runSession()
        try e.wait(s1, command: "ls"); try e.wait(s2, command: "ls")
        e.model.approvals.apply(.pending(pending("a2", session: s2, cmd: "ls")))
        e.model.select(tab: .session(s1))
        #expect(e.model.selectedPaneApproval == nil && e.model.approveSelectedPane() == false && sender.approved.isEmpty)
        #expect(e.model.needsYouRows.first { $0.id == s1 }?.isApprovable == false)
        #expect(e.model.needsYouRows.first { $0.id == s2 }?.isApprovable == true)
    }

    @Test func commandBarOffersApproveOnlyForPendingRows() throws {
        let e = try ShellEnv()
        let s1 = try e.runSession(), s2 = try e.runSession()
        try e.wait(s1, command: "ls"); try e.wait(s2, command: "rm -rf /")
        e.model.approvals.apply(.pending(pending("a1", session: s1, cmd: "ls")))
        e.model.commandBarPresenter = FakeCommandBarPresenter(); e.model.openCommandBar()
        let ctx = e.model.commandBar.context
        let rows = Dictionary(uniqueKeysWithValues: CommandBarEngine.results(query: "", scope: .all, context: ctx).items.compactMap { i -> (String, CommandBarItem)? in
            if case .needsYou(let r) = i.kind { return (r.id, i) } else { return nil }
        })
        #expect(rows[s1]?.hints.contains { $0.keys == "⌘↩" } == true && rows[s1]?.badge == "allowlisted")
        #expect(rows[s2]?.hints.contains { $0.keys == "⌘↩" } == false && rows[s2]?.badge == nil, "non-allowlisted: no approve hint, no badge")
    }
}
