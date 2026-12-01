import Testing
import Foundation
import WheelhouseCore
import SwiftUI
@testable import WheelhouseShell

/// Small checks of the approval UI internals (C). Acceptance tests are separate.
@MainActor
struct ApprovalInternalsTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func pend(_ id: String = "a1", session: String = "s1", cmd: String = "ls", exp: Int = 1_800_000_028) -> PendingApproval {
        PendingApproval(id: id, sessionId: session, command: cmd, expiresAt: exp, shownAt: t0)
    }

    @Test func armingThenReadyThenExpired() {
        let c = ApprovalCenter(clock: { [t0] in t0 }); c.apply(.pending(pend()))   // clock injected: `apply` stamps shownAt from it
        #expect(c.state(for: "a1", now: t0.addingTimeInterval(0.1)) == .arming)
        #expect(c.state(for: "a1", now: t0.addingTimeInterval(0.4)) == .ready)
        #expect(c.state(for: "a1", now: t0.addingTimeInterval(27.6)) == .expired)
        #expect(c.state(for: "zz", now: t0) == .gone)
    }
    @Test func approveSendsRawEchoOnlyWhenReady() {
        var now = t0
        let c = ApprovalCenter(clock: { now }), s = FakeApprovalSender(); c.sender = s
        let raw = "echo \u{202E}hi \n"
        c.apply(.pending(pend(cmd: raw)))
        #expect(!c.approve(id: "a1") && s.approved.isEmpty)   // arming
        now = t0.addingTimeInterval(1)
        #expect(c.approve(id: "a1") && s.approved.first?.command == raw)
        c.apply(.resolved(id: "a1", allowed: true, reason: "approved"))
        #expect(!c.approve(id: "a1") && c.pending.isEmpty)
    }
    @Test func orderingResetAndTimeout() {
        let c = ApprovalCenter()
        c.apply(.pending(pend("b", session: "s2", exp: 1_800_000_020))); c.apply(.pending(pend("a", exp: 1_800_000_010)))
        #expect(c.pending.map(\.id) == ["a", "b"])
        c.apply(.resolved(id: "a", allowed: false, reason: "timeout"))
        #expect(c.timedOutSessions == ["s1"])
        c.apply(.reset); #expect(c.pending.isEmpty && c.timedOutSessions.isEmpty)
    }
    @Test func reviewModeNeverCarriesApprove() {
        let req = PermissionRequestInfo(tool: "Bash", command: "rm -rf x", at: 0)
        let c = ApprovalBarContent.make(sessionId: "s1", running: true, waiting: true, pending: nil, request: req, timedOut: false, now: t0)
        #expect(c?.approvable == nil && c?.title == "Permission needed" && c?.canAlwaysAllow == true)
        #expect(ApprovalBarContent.make(sessionId: "s1", running: true, waiting: false, pending: nil, request: req, timedOut: false, now: t0) == nil)
        #expect(ApprovalBarContent.make(sessionId: "s1", running: true, waiting: true, pending: nil, request: .init(tool: "Edit", command: nil, at: 0), timedOut: false, now: t0) == nil)
        let late = ApprovalBarContent.make(sessionId: "s1", running: true, waiting: true, pending: pend(exp: 1_799_999_999), request: nil, timedOut: false, now: t0)
        #expect(late?.approvable == nil && late?.title == "Not approved in time")
    }
    @Test func rowsApprovableFirstAndSanitised() {
        let items = [SidebarSnapshot.NeedsYouItem(id: "s1", projectId: "p", projectName: "P", reason: "Permission · x", since: 5),
                     SidebarSnapshot.NeedsYouItem(id: "s2", projectId: "p", projectName: "P", reason: "Asked: ok?", since: 9),
                     SidebarSnapshot.NeedsYouItem(id: "s3", projectId: "p", projectName: "P", reason: "Permission · y", since: 1)]
        let rows = NeedsYouRows.build(items: items, pending: [pend(session: "s3", cmd: "a\u{202E}b")], requests: [:], titles: [:])
        #expect(rows.map(\.id) == ["s3", "s2", "s1"])
        #expect(rows[0].reasonText.hasPrefix("Can approve · ") && !rows[0].reasonText.contains("\u{202E}"))
        #expect(rows[1].isApprovable == false && rows[1].reasonText == "Asked: ok?")
    }
    @Test func keyTable() {
        let chords = AppShortcut.all.map { "\($0.chord.key.character)-\($0.chord.modifiers.rawValue)" }
        #expect(Set(chords).count == chords.count)
        for s in AppShortcut.all { #expect(KeyRouting.behaviour(s, in: .sheet) == .ignored) }
        #expect(KeyRouting.behaviour(.commandBar, in: .commandBar) == .run && KeyRouting.behaviour(.newSession, in: .commandBar) == .ignored)
        #expect(!AppShortcut.all.contains { $0.chord.key == .return && $0.chord.modifiers == .command })   // plain ⌘↩ stays the terminal's (ChordKey/reservedChords no longer exist: see M5 report)
    }
    @Test func rulesModelRevokeAndMeta() {
        var store = [ApprovalRule(id: "1", pattern: "ls", createdAt: 1_800_000_000, lastUsedAt: 1_800_007_200, useCount: 3), ApprovalRule(id: "2", pattern: "pwd", createdAt: 1_800_000_000)]
        let m = ApprovalRulesModel(load: { store }, remove: { id in store.removeAll { $0.id == id } }, now: { 1_800_010_800 })
        #expect(m.meta(store[0]).hasSuffix("last used 1h ago · used 3 times") && m.meta(store[1]).hasSuffix("never used"))
        m.revoke(id: "1"); #expect(m.rules.map(\.id) == ["2"])
        m.revoke(id: "2"); #expect(m.isEmpty)
    }
}
