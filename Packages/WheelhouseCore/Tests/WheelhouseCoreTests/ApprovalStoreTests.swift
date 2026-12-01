import Foundation
import GRDB
import Testing
@testable import WheelhouseCore

// docs/contracts/m5.md 1.1/1.2 store side. In-memory DBs only.

private let cmd = #"./gradlew :payments:test --tests "*BioKycCallback*""#

private func fixture() throws -> WheelhouseStore {
    let s = try WheelhouseStore(path: nil)
    try s.insert(Repo(id: "r1", name: "repo", path: "/code/repo", createdAt: 1))
    try s.insert(Project(id: "p1", repoId: "r1", name: "P1", createdAt: 1, lastActiveAt: 1))
    try s.insert(Session(id: "s1", projectId: "p1", title: "T", cwd: "/code/repo", startedAt: 1))
    try s.insert(Session(id: "s2", projectId: "p1", title: "T2", cwd: "/code/repo", startedAt: 1))
    return s
}
private func rows(_ s: WheelhouseStore, _ sql: String) throws -> [Row] { try s.db.read { try Row.fetchAll($0, sql: sql) } }

@Suite struct ApprovalStoreTests {
    @Test func addRuleIsIdempotent() throws {
        let s = try fixture()
        let a = try s.addApprovalRule(command: cmd, id: "a", now: 10)
        let b = try s.addApprovalRule(command: cmd, id: "b", now: 20)
        #expect(a.id == "a" && b.id == "a", "existing rule keeps its id")
        #expect(b.createdAt == 10 && b.pattern == cmd && b.tool == "Bash")
        #expect(try s.approvalRules().count == 1)
        #expect(try rows(s, "SELECT * FROM approval_rules WHERE pattern_kind = 'exact'").count == 1)
    }

    @Test func addRuleRejectsInvalid() throws {
        let s = try fixture()
        #expect(throws: ApprovalRuleError.empty) { try s.addApprovalRule(command: "  ", id: "x", now: 1) }
        #expect(throws: ApprovalRuleError.containsNUL) { try s.addApprovalRule(command: "a\0", id: "x", now: 1) }
        #expect(throws: ApprovalRuleError.containsInvisible) { try s.addApprovalRule(command: "a\u{202E}", id: "x", now: 1) }
        #expect(throws: ApprovalRuleError.tooLong(bytes: 4097)) { try s.addApprovalRule(command: String(repeating: "a", count: 4097), id: "x", now: 1) }
        #expect(try s.approvalRules().isEmpty, "a rejected command leaves no row")
        _ = try s.addApprovalRule(command: String(repeating: "a", count: 4096), id: "ok", now: 1)
        #expect(try s.approvalRules().count == 1)
    }

    @Test func addRuleStoresRawBytes() throws {
        let s = try fixture()
        let raw = "echo caf\u{E9}  \t\"x\"\n second "
        let r = try s.addApprovalRule(command: raw, id: "a", now: 1)
        #expect(r.pattern.utf8.elementsEqual(raw.utf8))
        #expect(try s.approvalRules()[0].pattern.utf8.elementsEqual(raw.utf8), "no trimming/normalising on store")
        // NFC and NFD are two distinct rules
        _ = try s.addApprovalRule(command: "echo cafe\u{301}", id: "b", now: 2)
        #expect(try s.approvalRules().count == 2)
    }

    @Test func rulesNewestFirst() throws {
        let s = try fixture()
        try s.addApprovalRule(command: "one", id: "a", now: 10)
        try s.addApprovalRule(command: "three", id: "c", now: 30)
        try s.addApprovalRule(command: "two", id: "b", now: 20)
        #expect(try s.approvalRules().map(\.pattern) == ["three", "two", "one"])
    }

    @Test func removeRuleTakesEffectOnNextRead() throws {
        let s = try fixture()
        try s.addApprovalRule(command: "one", id: "a", now: 10)
        try s.addApprovalRule(command: "two", id: "b", now: 20)
        #expect(ApprovalRules.match(try s.approvalRules(), tool: "Bash", command: "one") != nil)
        try s.removeApprovalRule(id: "a")
        #expect(ApprovalRules.match(try s.approvalRules(), tool: "Bash", command: "one") == nil)
        #expect(try s.approvalRules().map(\.id) == ["b"])
        try s.removeApprovalRule(id: "nope")   // unknown id: no throw
        // re-adding after revoke works
        try s.addApprovalRule(command: "one", id: "a2", now: 30)
        #expect(try s.approvalRules().first?.id == "a2")
    }

    private func approval(_ s: WheelhouseStore, _ id: String, session: String = "s1", command: String = cmd, decision: ApprovalDecisionRecord?, at: Int) throws {
        try s.insertPendingApproval(id: id, sessionId: session, tool: "Bash", command: command, cwd: "/x", at: at - 1)
        if let decision { try s.resolvePendingApproval(id: id, decision: decision, at: at) }
    }

    @Test func lastUsedAndCountDerivedFromAllowRows() throws {
        let s = try fixture()
        try s.addApprovalRule(command: cmd, id: "r", now: 5)
        #expect(try s.approvalRules()[0].lastUsedAt == nil && s.approvalRules()[0].useCount == 0)
        try approval(s, "a1", decision: .allow, at: 100)
        try approval(s, "a2", session: "s2", decision: .allow, at: 300)
        try approval(s, "a3", decision: .allow, at: 200)
        let r = try s.approvalRules()[0]
        #expect(r.useCount == 3 && r.lastUsedAt == 300)
        // a different command's allow row does not count
        try approval(s, "b1", command: cmd + " ", decision: .allow, at: 999)
        #expect(try s.approvalRules()[0].useCount == 3 && s.approvalRules()[0].lastUsedAt == 300)
    }

    @Test func denyAndFallthroughRowsDoNotCountAsUse() throws {
        let s = try fixture()
        try s.addApprovalRule(command: cmd, id: "r", now: 5)
        try approval(s, "d", decision: .deny, at: 100)
        try approval(s, "f", decision: .fallthrough, at: 200)
        try approval(s, "open", decision: nil, at: 300)
        let r = try s.approvalRules()[0]
        #expect(r.useCount == 0 && r.lastUsedAt == nil)
    }

    @Test func insertResolveRoundTrip() throws {
        let s = try fixture()
        try s.insertPendingApproval(id: "p", sessionId: "s1", tool: "Bash", command: cmd, cwd: "/work", at: 50)
        var r = try rows(s, "SELECT * FROM pending_approvals WHERE id = 'p'")[0]
        #expect((r["session_id"] as String) == "s1" && (r["tool"] as String) == "Bash")
        #expect((r["command"] as String) == cmd && (r["cwd"] as String) == "/work" && (r["created_at"] as Int) == 50)
        #expect((r["resolved_at"] as Int?) == nil && (r["decision"] as String?) == nil)
        try s.resolvePendingApproval(id: "p", decision: .allow, at: 60)
        r = try rows(s, "SELECT * FROM pending_approvals WHERE id = 'p'")[0]
        #expect((r["resolved_at"] as Int?) == 60 && (r["decision"] as String?) == "allow")
        // nil cwd round-trips
        try s.insertPendingApproval(id: "q", sessionId: "s1", tool: "Bash", command: "ls", cwd: nil, at: 1)
        #expect((try rows(s, "SELECT cwd FROM pending_approvals WHERE id = 'q'")[0]["cwd"] as String?) == nil)
    }

    @Test func resolveOnlyIfUnresolved() throws {
        let s = try fixture()
        try s.insertPendingApproval(id: "p", sessionId: "s1", tool: "Bash", command: cmd, cwd: nil, at: 50)
        try s.resolvePendingApproval(id: "p", decision: .fallthrough, at: 60)
        try s.resolvePendingApproval(id: "p", decision: .allow, at: 70)   // too late: must not flip to allow
        let r = try rows(s, "SELECT resolved_at, decision FROM pending_approvals WHERE id = 'p'")[0]
        #expect((r["resolved_at"] as Int) == 60 && (r["decision"] as String) == "fallthrough")
        #expect(try s.approvalRules().isEmpty)
    }

    @Test func expireUnresolvedOnlyTouchesOpenRows() throws {
        let s = try fixture()
        try approval(s, "done", decision: .allow, at: 100)
        try approval(s, "denied", decision: .deny, at: 110)
        try approval(s, "open1", decision: nil, at: 120)
        try approval(s, "open2", session: "s2", decision: nil, at: 130)
        #expect(try s.expireUnresolvedApprovals(at: 500) == 2)
        let m = Dictionary(uniqueKeysWithValues: try rows(s, "SELECT id, resolved_at, decision FROM pending_approvals").map {
            (($0["id"] as String), (($0["resolved_at"] as Int?), ($0["decision"] as String?)))
        })
        #expect(m["done"]?.0 == 100 && m["done"]?.1 == "allow")
        #expect(m["denied"]?.0 == 110 && m["denied"]?.1 == "deny")
        #expect(m["open1"]?.0 == 500 && m["open1"]?.1 == "fallthrough")
        #expect(m["open2"]?.0 == 500 && m["open2"]?.1 == "fallthrough")
        #expect(try s.expireUnresolvedApprovals(at: 600) == 0, "second run is a no-op")
    }

    @Test func latestPermissionRequestOnlyWhileWaiting() throws {
        let s = try fixture()
        let payload = #"{"tool":"Bash","command":"rm -rf build\nls"}"#
        // not waiting -> nil even with an event
        try s.recordEvent(sessionId: "s1", kind: "needsPermission", payloadJSON: payload, at: 10)
        #expect(try s.latestPermissionRequest(sessionId: "s1") == nil)
        try s.setSessionState(id: "s1", state: .waiting, reason: "Permission · rm -rf build", at: 10)
        let info = try #require(try s.latestPermissionRequest(sessionId: "s1"))
        #expect(info.tool == "Bash" && info.command == "rm -rf build\nls" && info.at == 10, "full raw command from the event payload")
        // newest permission request wins
        try s.recordEvent(sessionId: "s1", kind: "needsPermission", payloadJSON: #"{"tool":"Bash","command":"second"}"#, at: 20)
        #expect(try s.latestPermissionRequest(sessionId: "s1")?.command == "second")
        // an Edit request: tool carried, no command
        try s.recordEvent(sessionId: "s1", kind: "needsPermission", payloadJSON: #"{"tool":"Edit"}"#, at: 25)
        let e = try #require(try s.latestPermissionRequest(sessionId: "s1"))
        #expect(e.tool == "Edit" && e.command == nil)
        // answered (working) afterwards -> nil even if the state row still says waiting
        try s.recordEvent(sessionId: "s1", kind: "working", payloadJSON: nil, at: 30)
        #expect(try s.latestPermissionRequest(sessionId: "s1") == nil)
        // state left waiting -> nil
        try s.recordEvent(sessionId: "s2", kind: "needsPermission", payloadJSON: payload, at: 10)
        try s.setSessionState(id: "s2", state: .waiting, reason: nil, at: 10)
        #expect(try s.latestPermissionRequest(sessionId: "s2") != nil)
        try s.setSessionState(id: "s2", state: .idle, reason: nil, at: 11)
        #expect(try s.latestPermissionRequest(sessionId: "s2") == nil)
        #expect(try s.latestPermissionRequest(sessionId: "missing") == nil)
    }

    @Test func latestPermissionRequestIgnoresStateReason() throws {
        // The reason is a truncated display string; the command must come from the payload (contract 1.2).
        let s = try fixture()
        try s.recordEvent(sessionId: "s1", kind: "needsPermission", payloadJSON: #"{"tool":"Bash","command":"full command"}"#, at: 1)
        try s.setSessionState(id: "s1", state: .waiting, reason: "Permission · SOMETHING ELSE", at: 1)
        #expect(try s.latestPermissionRequest(sessionId: "s1")?.command == "full command")
    }
}
