import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseShell

// docs/contracts/m5.md 3.5.

@MainActor @Suite struct ApprovalRulesModelTests {
    /// Nov 20, 2026 12:00 UTC: the same calendar day in every timezone from -11 to +11.
    static let nov20: Int = {
        var c = DateComponents(); c.year = 2026; c.month = 11; c.day = 20; c.hour = 12
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return Int(cal.date(from: c)!.timeIntervalSince1970)
    }()
    final class Store { var rules: [ApprovalRule]; var removed: [String] = []; var failRemove = false; var failLoad = false
        init(_ r: [ApprovalRule]) { rules = r } }
    func model(_ s: Store, now: Int = nov20 + 7200) -> ApprovalRulesModel {
        ApprovalRulesModel(load: { if s.failLoad { throw PolicyErr() }; return s.rules },
                           remove: { id in if s.failRemove { throw PolicyErr() }; s.removed.append(id); s.rules.removeAll { $0.id == id } }, now: { now })
    }
    struct PolicyErr: Error {}
    func r(_ id: String, _ p: String, used: Int = 0, last: Int? = nil) -> ApprovalRule { ApprovalRule(id: id, pattern: p, createdAt: Self.nov20, lastUsedAt: last, useCount: used) }

    @Test func listsRulesInStoreOrder() {
        let s = Store([r("c", "three"), r("b", "two"), r("a", "one")])
        #expect(model(s).rules.map(\.pattern) == ["three", "two", "one"])
    }

    @Test func emptyState() {
        let m = model(Store([]))
        #expect(m.isEmpty && m.rules.isEmpty)
        let src = SourceFiles.text("Approvals/ApprovalRulesSheet.swift")
        #expect(src.contains("\"No approval rules\"") && src.contains("Use “Always allow this exact command” on a permission request to add one."))
        #expect(src.contains("Wheelhouse can approve these exact commands for you. Anything else stays with Claude's own prompt. Matching is exact: a different space, quote or argument is a different command."))
        #expect(src.contains("\"Approval rules\"") && src.contains("\"Revoke\"") && src.contains("\"Done\""))
        #expect(src.contains("width: 480, height: 420"))
    }

    @Test func metaCopy() {
        let m = model(Store([]))
        #expect(m.meta(r("a", "x", used: 3, last: Self.nov20 + 0)) == "Added Nov 20 · last used 2h ago · used 3 times")
        #expect(m.meta(r("a", "x")) == "Added Nov 20 · never used")
        #expect(m.meta(r("a", "x", used: 0, last: nil)).hasSuffix("never used"))
    }

    @Test func revokeIsImmediateAndRemovesOnlyThatRule() {
        let s = Store([r("a", "one"), r("b", "two"), r("c", "three")])
        let m = model(s)
        m.revoke(id: "b")
        #expect(s.removed == ["b"] && m.rules.map(\.id) == ["a", "c"], "the store is hit at once, with no confirmation step")
        m.revoke(id: "a"); m.revoke(id: "c")
        #expect(m.isEmpty && s.rules.isEmpty)
        m.revoke(id: "ghost")   // unknown id: no crash, no phantom rule
        #expect(m.isEmpty)
    }

    @Test func keyboardSelectionAndBackspaceRevoke() {
        let s = Store([r("a", "one"), r("b", "two"), r("c", "three")])
        let m = model(s)
        m.move(1); #expect(m.selectedID == "a")
        m.move(1); m.move(1); m.move(1); #expect(m.selectedID == "c", "clamped, no wrap")
        m.move(-1); m.move(-1); m.move(-1); #expect(m.selectedID == "a")
        m.move(1); m.revokeSelected()
        #expect(s.removed == ["b"] && m.rules.map(\.id) == ["a", "c"])
        m.selectedID = nil; m.revokeSelected()
        #expect(s.removed == ["b"], "⌫ with nothing selected revokes nothing")
    }

    @Test func storeFailuresNeverFakeASuccess() {
        let s = Store([r("a", "one")]); s.failRemove = true
        let m = model(s)
        m.revoke(id: "a")
        #expect(m.rules.map(\.id) == ["a"], "a failed revoke leaves the rule listed")
        #expect(m.error == "Could not revoke the rule.", "a failed revoke is reported (the error is set after the reload that refreshes the list)")
        s.failLoad = true; m.reload()
        #expect(m.error != nil && m.rules.isEmpty)
    }

    @Test func realStoreRoundTripRevokeTakesEffectOnNextRead() throws {
        let store = try WheelhouseStore(path: nil)
        try store.addApprovalRule(command: "old", id: "r1", now: 10)
        try store.addApprovalRule(command: "new", id: "r2", now: 20)
        let m = ApprovalRulesModel(store: store)
        #expect(m.rules.map(\.pattern) == ["new", "old"])
        m.revoke(id: "r2")
        #expect(try store.approvalRules().map(\.id) == ["r1"], "what wheelhoused reads on its next request")
        #expect(ApprovalRules.match(try store.approvalRules(), tool: "Bash", command: "new") == nil)
        #expect(ApprovalRulesModel(store: nil).isEmpty)
    }
}
