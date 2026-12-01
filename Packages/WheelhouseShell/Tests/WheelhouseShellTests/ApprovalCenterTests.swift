import Testing
import Foundation
@testable import WheelhouseShell

// docs/contracts/m5.md 3.1 (and I4 timing): arming 0.35 s, ready, expiry at expiresAt - 0.5.

@MainActor @Suite struct ApprovalCenterTests {
    let clock = TestClock()
    let sender = FakeApprovalSender()
    func center() -> ApprovalCenter { let c = ApprovalCenter(clock: { [clock] in clock.now }); c.sender = sender; return c }
    var exp: Int { Int(t0.timeIntervalSince1970) + 28 }

    @Test func armDelayIsThreeFiftyMillis() { #expect(ApprovalCenter.armDelay == 0.35) }

    @Test func armingThenReady() {
        let c = center(); c.apply(.pending(pending()))
        #expect(c.state(for: "a1", now: t0) == .arming)
        #expect(c.state(for: "a1", now: t0.addingTimeInterval(0.349)) == .arming)
        #expect(c.state(for: "a1", now: t0.addingTimeInterval(0.35)) == .ready)
        #expect(c.state(for: "a1", now: t0.addingTimeInterval(10)) == .ready)
    }

    @Test func armingClockStartsAtLocalReceipt() {
        // shownAt = local receipt time: a pending that arrives later arms later, whatever the value in the event says
        let c = center()
        clock.advance(100)
        c.apply(.pending(pending(expires: exp + 200, shown: t0)))   // stale shownAt in the event is ignored
        #expect(c.state(for: "a1", now: clock.now.addingTimeInterval(0.1)) == .arming)
        #expect(c.state(for: "a1", now: clock.now.addingTimeInterval(0.36)) == .ready)
    }

    @Test func expiresHalfASecondBeforeExpiresAt() {
        let c = center(); c.apply(.pending(pending()))
        let end = Date(timeIntervalSince1970: Double(exp))
        #expect(c.state(for: "a1", now: end.addingTimeInterval(-0.51)) == .ready)
        #expect(c.state(for: "a1", now: end.addingTimeInterval(-0.5)) == .expired)
        #expect(c.state(for: "a1", now: end) == .expired)
        #expect(c.state(for: "a1", now: end.addingTimeInterval(5)) == .expired)
    }

    @Test func resolveRemovesAndResetEmpties() {
        let c = center()
        c.apply(.pending(pending("a1", session: "s1"))); c.apply(.pending(pending("a2", session: "s2")))
        c.apply(.resolved(id: "a1", allowed: true, reason: "approved"))
        #expect(c.pending.map(\.id) == ["a2"] && c.state(for: "a1", now: t0) == .gone)
        c.apply(.resolved(id: "unknown", allowed: false, reason: "stale"))   // unknown id: no-op
        #expect(c.pending.count == 1)
        c.apply(.reset)
        #expect(c.pending.isEmpty && c.state(for: "a2", now: t0) == .gone && c.pending(forSession: "s2") == nil)
    }

    @Test func approveOnlyWhenReadyAndSendsExactRawEcho() {
        let c = center()
        let raw = "echo caf\u{E9}  \u{202E}x \t\r\nsecond line \n"   // hostile bytes: must be echoed untouched
        c.apply(.pending(pending(cmd: raw)))
        #expect(c.approve(id: "a1") == false && sender.approved.isEmpty, "arming: nothing sent")
        clock.advance(0.34); #expect(c.approve(id: "a1") == false && sender.approved.isEmpty)
        clock.advance(0.02)
        #expect(c.approve(id: "a1") == true)
        #expect(sender.approved.count == 1 && sender.approved[0].id == "a1")
        #expect(Array(sender.approved[0].command.utf8) == Array(raw.utf8), "byte-equal echo, no sanitising or trimming")
    }

    @Test func approveWhenGoneOrExpiredSendsNothing() {
        let c = center()
        #expect(c.approve(id: "nope") == false)
        c.apply(.pending(pending()))
        clock.now = Date(timeIntervalSince1970: Double(exp))
        #expect(c.approve(id: "a1") == false)
        c.apply(.resolved(id: "a1", allowed: false, reason: "timeout"))
        clock.now = t0.addingTimeInterval(1)
        #expect(c.approve(id: "a1") == false && sender.approved.isEmpty)
    }

    @Test func approveWithoutSenderIsSafe() {
        let c = ApprovalCenter(clock: { [clock] in clock.now })
        c.apply(.pending(pending())); clock.advance(1)
        _ = c.approve(id: "a1")   // no crash with no sender
    }

    @Test func dismissHandsToReviewAndNeverApproves() {
        let c = center(); c.apply(.pending(pending()))
        c.dismiss(id: "a1")
        #expect(sender.dismissed == ["a1"] && sender.approved.isEmpty)
    }

    @Test func orderedByExpiryThenId() {
        let c = center()
        c.apply(.pending(pending("c", session: "s3", expires: exp + 5)))
        c.apply(.pending(pending("b", session: "s2", expires: exp)))
        c.apply(.pending(pending("a", session: "s1", expires: exp)))
        c.apply(.pending(pending("z", session: "s4", expires: exp - 10)))
        #expect(c.pending.map(\.id) == ["z", "a", "b", "c"])
    }

    @Test func pendingForSessionIsThatSessionsOwn() {
        let c = center()
        c.apply(.pending(pending("a1", session: "s1"))); c.apply(.pending(pending("a2", session: "s2")))
        #expect(c.pending(forSession: "s1")?.id == "a1" && c.pending(forSession: "s2")?.id == "a2" && c.pending(forSession: "s3") == nil)
    }

    @Test func eachApprovalArmsIndependently() {
        let c = center()
        c.apply(.pending(pending("old", session: "s1")))
        clock.advance(1)
        c.apply(.pending(pending("new", session: "s2")))   // a late insertion is arming even though the older one is ready
        #expect(c.state(for: "old", now: clock.now) == .ready && c.state(for: "new", now: clock.now) == .arming)
        #expect(c.approve(id: "new") == false)
        #expect(c.approve(id: "old") == true && sender.approved.map(\.id) == ["old"])
    }
}
