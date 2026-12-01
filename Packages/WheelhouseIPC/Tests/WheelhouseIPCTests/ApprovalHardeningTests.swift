import Foundation
import CryptoKit
import Testing
import WheelhouseIPC
import WheelhouseDaemon

// docs/contracts/m5.md hardening round: N2 revoked-before-approve, N3 same-connection approve, N4 failed send, N7 log, N10 malformed request, 1 MB cap, timer.

private let gradle = #"./gradlew :payments:test --tests "*BioKycCallback*""#
private func silence(_ c: Connection, _ secs: Double = 0.4, _ f: (Message) -> Bool) -> Bool {
    let end = Date().addingTimeInterval(secs)
    while Date() < end { guard let m = c.receive(timeout: end.timeIntervalSinceNow) else { return true }; if f(m) { return false } }
    return true
}
private final class Flag: @unchecked Sendable { private let l = NSLock(); private var v: Bool; init(_ v: Bool) { self.v = v }
    var value: Bool { get { l.lock(); defer { l.unlock() }; return v } set { l.lock(); v = newValue; l.unlock() } } }

@Suite(.serialized) struct ApprovalHardeningTests {
    @Test func revokedBetweenPendingAndApproveFallsThroughWithReasonRevoked() throws {
        let allowed = Flag(true), sink = RecSink()
        let rig = try Rig(policy: ClosurePolicy { _, _ in allowed.value }, sink: sink)
        let sub = try rig.subscribe()
        let hook = try rig.request(gradle)
        let p = try #require(sub.pending())
        allowed.value = false   // the rule is revoked while the approval is on screen
        sub.send(Message(type: .approve, command: gradle, approvalId: p.approvalId))
        let r = try #require(sub.resolved())
        #expect(r.decision == .fallThrough && r.reason == "revoked" && r.approvalId == p.approvalId)
        #expect(hook.decision()?.decision == .fallThrough, "the hook is never told to allow")
        #expect(waitUntil { sink.resolutions.contains { $0.id == p.approvalId && $0.decision == "fallthrough" } })
        #expect(rig.daemon.state(of: "s1") == .waiting, "no .working: nothing was approved")
    }

    @Test func policyErrorAtApproveTimeAlsoFallsThrough() throws {
        let ok = Flag(true)
        let rig = try Rig(policy: ClosurePolicy { _, _ in if ok.value { return true }; throw PolicyError() })
        let sub = try rig.subscribe(); let hook = try rig.request(gradle)
        let p = try #require(sub.pending())
        ok.value = false
        sub.send(Message(type: .approve, command: gradle, approvalId: p.approvalId))
        #expect(sub.resolved()?.decision == .fallThrough)
        #expect(hook.decision()?.decision == .fallThrough)
    }

    @Test func stillAllowlistedAtApproveTimeIsAllowed() throws {
        let rig = try Rig(policy: ClosurePolicy { _, c in c == gradle })
        let sub = try rig.subscribe(); let hook = try rig.request(gradle)
        let p = try #require(sub.pending())
        sub.send(Message(type: .approve, command: gradle, approvalId: p.approvalId))
        #expect(sub.resolved()?.reason == "approved" && hook.decision()?.decision == .allow)
    }

    @Test func approveFromTheHooksOwnConnectionIsStaleAndIgnored() throws {
        let rig = try Rig(policy: ClosurePolicy { _, _ in true })
        let sub = try rig.subscribe()
        let hook = try rig.request(gradle)
        let p = try #require(sub.pending())
        // the hook (the agent's side) tries to approve its own request, with a perfect echo
        hook.send(Message(type: .approve, command: gradle, approvalId: p.approvalId))
        let s = try #require(hook.resolved(), "stale reply to the sender")
        #expect(s.reason == "stale" && s.decision == .fallThrough)
        #expect(silence(sub) { $0.type == .approvalResolved }, "the UI sees no resolution")
        hook.send(Message(type: .deny, approvalId: p.approvalId))
        #expect(hook.resolved()?.reason == "stale", "deny from the hook connection is ignored too")
        #expect(rig.daemon.state(of: "s1") == .waiting)
        // the UI can still answer
        sub.send(Message(type: .approve, command: gradle, approvalId: p.approvalId))
        #expect(sub.resolved()?.decision == .allow && hook.decision()?.decision == .allow)
    }

    @Test func failedSendOfTheAllowNeverRecordsAnAllow() throws {
        // Hook socket gone: whichever path wins (EOF -> hookGone, or the failed write), the outcome is hookGone/fallthrough, never allow.
        for _ in 0..<15 {
            let sink = RecSink()
            let rig = try Rig(policy: ClosurePolicy { _, _ in true }, sink: sink)
            let sub = try rig.subscribe()
            let hook = try rig.request(gradle)
            let p = try #require(sub.pending())
            hook.close()
            sub.send(Message(type: .approve, command: gradle, approvalId: p.approvalId))
            let r = try #require(next(sub) { $0.type == .approvalResolved && $0.approvalId == p.approvalId && $0.reason != "stale" })   // a stale reply to our own approve may race ahead of the broadcast
            #expect(r.reason == "hookGone" && r.decision == .fallThrough, "got \(r.reason ?? "nil") \(String(describing: r.decision))")
            #expect(waitUntil { sink.resolutions.contains { $0.id == p.approvalId } })
            #expect(sink.resolutions.filter { $0.id == p.approvalId }.map(\.decision) == ["fallthrough"], "DB records fallthrough")
            #expect(rig.daemon.state(of: "s1") == .waiting, "no .working for an allow nobody received")
        }
    }

    @Test func holdTimerCountsFromRequestReceiptNotFromPolicyCompletion() throws {
        let rig = try Rig(policy: ClosurePolicy { _, _ in usleep(600_000); return true }, timeout: 1.6)
        let sub = try rig.subscribe()
        let t0 = Date()
        let hook = try rig.request(gradle)
        let p = try #require(sub.pending(timeout: 3))
        let exp = try #require(p.expiresAt)
        #expect(exp <= Int(t0.timeIntervalSince1970 + 1.6) + 1, "advertised expiry is request time + hold")
        let r = try #require(sub.resolved(timeout: 5))
        let elapsed = Date().timeIntervalSince(t0)
        #expect(r.reason == "timeout" && elapsed >= 1.4 && elapsed < 2.1, "timeout fired \(elapsed) s after the request (policy took 0.6 s)")
        #expect(hook.decision()?.decision == .fallThrough)
    }

    // MARK: malformed input
    @Test func undecodableApprovalRequestIsAnsweredFallthroughAtOnce() throws {
        let rig = try Rig(policy: ClosurePolicy { _, _ in true })
        let c = try RawClient(path: rig.env.socket)
        c.write(Array(#"{"type":"approvalRequest","sessionId":123,"payload":["not","a","string"]}"#.utf8) + [10])
        let line = try #require(c.readLine(timeout: 2), "the hook is answered immediately, not left to its deadline")
        #expect(line.contains("approvalDecision") && line.contains("fallthrough") && !line.contains("\"allow\""))
        // other garbage is just skipped and the connection stays usable
        c.write(Array("garbage\n".utf8))
        let sub = try rig.subscribe()
        let hook = try rig.request(gradle)
        let p = try #require(sub.pending())
        sub.send(Message(type: .approve, command: gradle, approvalId: p.approvalId))
        #expect(hook.decision()?.decision == .allow)
    }

    @Test func missingTypeOrUnknownTypeNeverAllows() throws {
        let rig = try Rig(policy: ClosurePolicy { _, _ in true })
        let c = try RawClient(path: rig.env.socket)
        for bad in [#"{"sessionId":"s1","command":"ls"}"#, #"{"type":"approve","command":"ls","approvalId":"x"}"#, #"{"type":"nonsense"}"#, "[]", "null", "{"] {
            c.write(Array(bad.utf8) + [10])
        }
        let sub = try rig.subscribe()
        #expect(silence(sub) { $0.type == .approvalPending || $0.decision == .allow })
        #expect(rig.daemon.state(of: "s1") == nil)
    }

    @Test func unterminatedBufferOverOneMegabyteDropsThePeer() throws {
        let rig = try Rig(policy: ClosurePolicy { _, _ in true })
        let c = try RawClient(path: rig.env.socket)
        let chunk = [UInt8](repeating: 0x78, count: 64 * 1024)
        var sent = 0
        while sent < 1_400_000 { if !c.write(chunk) { break }; sent += chunk.count }
        #expect(c.waitForEOF(timeout: 5), "the daemon closes a peer that never terminates its line")
        // a normal 200 KB line is still accepted
        let ok = try RawClient(path: rig.env.socket)
        let big = #"{"type":"approvalRequest","sessionId":"s1","command":""# + String(repeating: "y", count: 200_000) + #""}"#
        ok.write(Array(big.utf8) + [10])
        let line = try #require(ok.readLine(timeout: 3))
        #expect(line.contains("fallthrough"))
        // and the daemon is alive for everyone else
        let sub = try rig.subscribe(); let hook = try rig.request(gradle)
        #expect(sub.pending() != nil); _ = hook
    }

    // MARK: log (N7)
    private func shortHash(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() }

    @Test func logIsOwnerOnlyAndCarriesLengthAndHashInsteadOfTheCommand() throws {
        unsetenv("WHEELHOUSE_LOG_FULL")
        let secret = "curl -H 'Authorization: Bearer SECRET123' https://x"
        let rig = try Rig(policy: ClosurePolicy { _, c in c == secret })
        let sub = try rig.subscribe(); let hook = try rig.request(secret)
        let p = try #require(sub.pending())
        sub.send(Message(type: .approve, command: secret, approvalId: p.approvalId))
        _ = hook.decision()
        #expect(waitUntil { ((try? String(contentsOfFile: rig.env.log, encoding: .utf8)) ?? "").contains("approvalResolved") })
        let attrs = try FileManager.default.attributesOfItem(atPath: rig.env.log)
        #expect((attrs[.posixPermissions] as? Int) == 0o600)
        let text = try String(contentsOfFile: rig.env.log, encoding: .utf8)
        #expect(!text.contains("SECRET123") && !text.contains("Authorization"), "no command text in the log")
        let req = try #require(text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }.first { $0["type"] as? String == "approvalRequest" })
        #expect(req["command"] == nil && req["commandLen"] as? String == String(secret.utf8.count) && req["commandHash"] as? String == shortHash(secret))
        #expect(text.contains("approved"))
    }

    @Test func fullLoggingIsOptIn() throws {
        setenv("WHEELHOUSE_LOG_FULL", "1", 1); defer { unsetenv("WHEELHOUSE_LOG_FULL") }
        let rig = try Rig(policy: ClosurePolicy { _, _ in true })
        let hook = try rig.request("echo visible-in-full-mode"); _ = hook
        #expect(waitUntil { ((try? String(contentsOfFile: rig.env.log, encoding: .utf8)) ?? "").contains("visible-in-full-mode") })
    }

    @Test func socketIsOwnerOnlyFromTheFirstInstant() throws {
        let rig = try Rig(policy: nil)
        let attrs = try FileManager.default.attributesOfItem(atPath: rig.env.socket)
        #expect((attrs[.posixPermissions] as? Int) == 0o600)
    }
}
