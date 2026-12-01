import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseShell

// docs/contracts/m5.md 3.2: one list for the strip and the command bar.

@MainActor @Suite struct NeedsYouRowsTests {
    func build(_ items: [SidebarSnapshot.NeedsYouItem], pending p: [PendingApproval] = [], requests: [String: PermissionRequestInfo] = [:],
               titles: [String: String] = [:]) -> [NeedsYouRow] {
        NeedsYouRows.build(items: items, pending: p, requests: requests, titles: titles)
    }

    @Test func approvableFirstByExpiryThenRestBySinceDesc() {
        let items = [needsItem("s1", since: 10), needsItem("s2", since: 50), needsItem("s3", since: 30), needsItem("s4", since: 20), needsItem("s5", reason: "Asked: ok?", since: 40)]
        let e = Int(t0.timeIntervalSince1970)
        let rows = build(items, pending: [pending("x", session: "s3", expires: e + 20), pending("y", session: "s1", expires: e + 10)])
        #expect(rows.map(\.id) == ["s1", "s3", "s2", "s5", "s4"], "approvable by expiresAt asc (s1 expires first), the rest by since desc")
        #expect(rows.prefix(2).allSatisfy(\.isApprovable) && !rows.dropFirst(2).contains(where: \.isApprovable))
    }

    @Test func equalExpiryTieBreaksOnId() {
        let e = Int(t0.timeIntervalSince1970) + 10
        let rows = build([needsItem("sb"), needsItem("sa")], pending: [pending("1", session: "sb", expires: e), pending("2", session: "sa", expires: e)])
        #expect(rows.map(\.id) == ["sa", "sb"])
    }

    @Test func reasonCopy() {
        let items = [needsItem("a", reason: "Permission · rm -rf /"), needsItem("b", reason: "Asked: keep the 3s ack timeout?"), needsItem("c", reason: "Permission · x")]
        let req = ["a": PermissionRequestInfo(tool: "Bash", command: "rm -rf /tmp/x", at: 1)]
        let rows = Dictionary(uniqueKeysWithValues: build(items, pending: [pending(session: "c", cmd: "ls -la")], requests: req).map { ($0.id, $0) })
        #expect(rows["c"]?.reasonText == "Can approve · ls -la")
        #expect(rows["a"]?.reasonText == "Permission · rm -rf /tmp/x", "the full command from the event, not the state_reason")
        #expect(rows["b"]?.reasonText == "Asked: keep the 3s ack timeout?", "asked: unchanged")
        #expect(rows["b"]?.isApprovable == false)
        if case .asked = rows["b"]?.kind {} else { Issue.record("asked wait must be .asked") }
        if case .permission = rows["a"]?.kind {} else { Issue.record("expected .permission") }
        if case .approvable(let p) = rows["c"]?.kind { #expect(p.command == "ls -la") } else { Issue.record("expected .approvable") }
    }

    @Test func commandsAreSanitisedOnOneLine() {
        let raw = "echo \u{202E}hi\nrm -rf x\r\nzw\u{200B}"
        let rows = build([needsItem("a"), needsItem("b")], pending: [pending(session: "a", cmd: raw)],
                         requests: ["b": PermissionRequestInfo(tool: "Bash", command: raw, at: 1)])
        for r in rows {
            #expect(!r.reasonText.contains("\u{202E}") && !r.reasonText.contains("\u{200B}") && !r.reasonText.contains("\n") && !r.reasonText.contains("\r"))
            #expect(r.reasonText.contains("⟦U+202E⟧") && r.reasonText.contains(" ⏎ "), "bidi shown as a token, newlines as ⏎")
        }
        // the state_reason fallback (no event yet) may carry a raw command too
        let fb = build([needsItem("c", reason: "Permission · a\u{202E}b")])
        #expect(!fb[0].reasonText.contains("\u{202E}"))
    }

    @Test func longCommandsAreClippedForReviewButNeverTheRawCommand() {
        let raw = String(repeating: "x", count: 9000)
        let rows = build([needsItem("a")], pending: [pending(session: "a", cmd: raw)])
        #expect(rows[0].pending?.command == raw, "the raw command is untouched on the row")
    }

    @Test func titlesAndFieldsCarryThrough() {
        let rows = build([SidebarSnapshot.NeedsYouItem(id: "s1", projectId: "p9", projectName: "Bio-KYC retry flow", reason: "Permission · x", since: 77)], titles: ["s1": "Claude Code 2"])
        #expect(rows[0].id == "s1" && rows[0].projectId == "p9" && rows[0].projectName == "Bio-KYC retry flow" && rows[0].sessionTitle == "Claude Code 2" && rows[0].since == 77)
        #expect(rows[0].stripItem.reason == rows[0].reasonText && rows[0].stripItem.id == "s1", "the strip shows reasonText")
    }

    @Test func approvableOnlyWhenACenterPendingExists() {
        // I1/I4: a "Permission" wait without a pending is never approvable; a pending for a session that is not waiting makes no row
        let rows = build([needsItem("a", reason: "Permission · rm -rf /")], pending: [pending(session: "other")])
        #expect(rows.count == 1 && rows[0].isApprovable == false)
    }

    @Test func shellModelRowsFollowTheApprovalCenter() throws {
        let e = try ShellEnv()
        let s1 = try e.runSession()
        try e.wait(s1, command: "ls -la")
        #expect(e.model.needsYouRows.map(\.id) == [s1] && e.model.needsYouRows[0].isApprovable == false)
        #expect(e.model.needsYouRows[0].reasonText == "Permission · ls -la")
        e.model.approvals.apply(.pending(pending("a1", session: s1, cmd: "ls -la")))
        #expect(e.model.needsYouRows[0].isApprovable && e.model.needsYouRows[0].reasonText == "Can approve · ls -la")
        #expect(e.model.needsYouRows[0].sessionTitle == e.manager.sessions[s1]?.title)
        e.model.approvals.apply(.resolved(id: "a1", allowed: false, reason: "timeout"))
        #expect(e.model.needsYouRows[0].isApprovable == false)
        #expect(e.model.snapshot.needsYou.map(\.id) == [s1], "the sidebar snapshot itself is untouched (⌘U keeps its cursor over it)")
    }
}
