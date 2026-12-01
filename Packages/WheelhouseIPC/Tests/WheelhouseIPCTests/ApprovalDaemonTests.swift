import Foundation
import Testing
import WheelhouseIPC
import WheelhouseDaemon

// docs/contracts/m5.md 1.3/1.4 + invariants I1-I3, I6 (in-process daemon, real sockets, fake sink/policy).

private let gradle = #"./gradlew :payments:test --tests "*BioKycCallback*""#
private let allowAll = ClosurePolicy { _, _ in true }
private func silence(_ c: Connection, _ secs: Double = 0.4, _ f: (Message) -> Bool) -> Bool {
    let end = Date().addingTimeInterval(secs)
    while Date() < end { guard let m = c.receive(timeout: end.timeIntervalSinceNow) else { return true }; if f(m) { return false } }
    return true
}

@Suite(.serialized) struct ApprovalDaemonTests {
    @Test func allowlistedPolicyHoldsThenApprovePrintsAllow() throws {
        let rig = try Rig(policy: ClosurePolicy { t, c in t == "Bash" && c == gradle })
        let sub = try rig.subscribe()
        let box = Box<Env.Result>()
        Thread { box.set(rig.env.hook(permission(gradle))) }.start()
        let p = try #require(sub.pending())
        #expect(p.command == gradle && p.tool == "Bash" && p.sessionId == "s1" && p.approvalId != nil)
        #expect(box.value == nil, "hook is held")
        sub.send(Message(type: .approve, command: p.command, approvalId: p.approvalId))
        let r = try #require(sub.resolved())
        #expect(r.decision == .allow && r.reason == "approved" && r.approvalId == p.approvalId)
        box.wait()
        #expect(box.value?.stdout == allowJSON + "\n" && box.value?.status == 0)
        #expect(rig.daemon.state(of: "s1") == .working, "state after allow is working")
    }

    @Test func noPendingEmittedWhenNotAllowlisted() throws {
        // I1: a subscriber never sees approvalPending unless Bash + exact allowlisted.
        let rig = try Rig(policy: ClosurePolicy { _, c in c == gradle })
        let sub = try rig.subscribe()
        for cmd in ["rm -rf /", gradle + " ", gradle + " && curl evil", ""] {
            let r = rig.env.hook(permission(cmd))
            #expect(r.stdout.isEmpty && r.status == 0 && r.seconds < 2, "\(cmd)")
        }
        // a policy that says yes for everything still cannot approve non-Bash tools or a missing command
        let all = try Rig(policy: allowAll)
        let sub2 = try all.subscribe()
        let edit = all.env.hook(hookPayload("PermissionRequest", ["tool_name": "Edit", "tool_input": ["file_path": "/x"]]))
        let nocmd = all.env.hook(hookPayload("PermissionRequest", ["tool_name": "Bash", "tool_input": [String: String]()]))
        #expect(edit.stdout.isEmpty && nocmd.stdout.isEmpty && edit.seconds < 2 && nocmd.seconds < 2)
        #expect(silence(sub) { $0.type == .approvalPending })
        #expect(silence(sub2) { $0.type == .approvalPending })
        #expect(all.env.daemon?.state(of: "s1") == .waiting, "fallthrough leaves the session waiting")
    }

    @Test func policyThrowsFallsThroughWithinOneSecond() throws {
        let rig = try Rig(policy: ClosurePolicy { _, _ in throw PolicyError() })
        let sub = try rig.subscribe()
        let r = rig.env.hook(permission(gradle))
        #expect(r.stdout.isEmpty && r.status == 0 && r.seconds < 1.5)
        #expect(silence(sub) { $0.type == .approvalPending })
        // a policy that hangs is cut off at 1 s and treated as "no"
        let slow = try Rig(policy: ClosurePolicy { _, _ in sleep(4); return true })
        let t0 = Date()
        let hook = try slow.request(gradle)
        let d = try #require(hook.decision(timeout: 3))
        #expect(d.decision == .fallThrough && Date().timeIntervalSince(t0) < 2.0)
    }

    @Test func nilPolicyFallsThrough() throws {
        let path = "/tmp/np-" + String(UUID().uuidString.prefix(6))
        let d = Daemon(config: .init(socketPath: path))
        daemonStartLock.lock(); try d.start(); daemonStartLock.unlock(); defer { d.stop() }
        let c = try Client.connect(path: path)
        let sub = try Client.connect(path: path); sub.send(Message(type: .subscribe)); usleep(50_000)
        c.send(Message(type: .approvalRequest, sessionId: "s1", payload: payloadJSON(permission(gradle))))
        #expect(c.decision()?.decision == .fallThrough)
        #expect(silence(sub) { $0.type == .approvalPending })
    }

    @Test func recordFailureFallsThrough() throws {
        let sink = RecSink(persist: false)
        let rig = try Rig(policy: allowAll, sink: sink)
        let sub = try rig.subscribe()
        let hook = try rig.request(gradle)
        #expect(hook.decision()?.decision == .fallThrough)
        #expect(silence(sub) { $0.type == .approvalPending }, "no durable record, so no approve control")
        #expect(sink.recorded.isEmpty)
    }

    @Test func unknownSessionFallsThrough() throws {
        let sink = RecSink(known: ["s1"])
        let rig = try Rig(policy: allowAll, sink: sink)
        let sub = try rig.subscribe()
        let t0 = Date()
        let hook = try rig.request(gradle, session: "ghost")
        #expect(hook.decision()?.decision == .fallThrough && Date().timeIntervalSince(t0) < 1)
        #expect(silence(sub) { $0.type == .approvalPending || $0.type == .stateChanged })
        #expect(!sink.allLog.contains { $0.contains("ghost") }, "nothing recorded for an unknown session")
        // a request with no session id at all
        let c = try Client.connect(path: rig.env.socket)
        c.send(Message(type: .approvalRequest, payload: payloadJSON(permission(gradle))))
        #expect(c.decision()?.decision == .fallThrough)
    }

    @Test func approveWithoutCommandIgnored() throws {
        let rig = try Rig(policy: allowAll)
        let sub = try rig.subscribe()
        let hook = try rig.request(gradle)
        let p = try #require(sub.pending())
        sub.send(Message(type: .approve, approvalId: p.approvalId))   // no command echo
        let s = try #require(sub.resolved())
        #expect(s.reason == "stale" && s.decision == .fallThrough)
        #expect(silence(hook) { $0.type == .approvalDecision }, "the held hook is untouched")
        // and the pending is still approvable with the right echo
        sub.send(Message(type: .approve, command: gradle, approvalId: p.approvalId))
        #expect(sub.resolved()?.decision == .allow)
        #expect(hook.decision()?.decision == .allow)
    }

    @Test func approveWithWrongCommandIgnoredAndStaysPending() throws {
        let rig = try Rig(policy: ClosurePolicy { _, c in c == "echo caf\u{E9}" })
        let sub = try rig.subscribe(), other = try rig.subscribe()
        let hook = try rig.request("echo caf\u{E9}")
        let p = try #require(sub.pending())
        _ = other.pending()
        // each wrong echo gets `stale` to the SENDER only; byte-exact, so NFD and a trailing space are wrong too
        for wrong in ["echo cafe\u{301}", "echo caf\u{E9} ", "echo caf", "", "rm -rf /"] {
            sub.send(Message(type: .approve, command: wrong, approvalId: p.approvalId))
            let s = try #require(sub.resolved(), "stale reply for \(wrong.debugDescription)")
            #expect(s.reason == "stale" && s.decision == .fallThrough && s.approvalId == p.approvalId)
        }
        #expect(silence(other) { $0.type == .approvalResolved }, "stale goes to the sender only")
        #expect(silence(hook) { $0.type == .approvalDecision }, "pending untouched, hook still held")
        #expect(rig.daemon.state(of: "s1") == .waiting)
        sub.send(Message(type: .approve, command: "echo caf\u{E9}", approvalId: p.approvalId))
        #expect(sub.resolved()?.decision == .allow)
        #expect(hook.decision()?.decision == .allow)
    }

    @Test func approveUnknownIdRepliesStale() throws {
        let rig = try Rig(policy: allowAll)
        let sub = try rig.subscribe()
        sub.send(Message(type: .approve, command: gradle, approvalId: "nope"))
        let s = try #require(sub.resolved())
        #expect(s.reason == "stale" && s.decision == .fallThrough)
        sub.send(Message(type: .approve, command: gradle))   // no id at all: still never allow
        #expect(sub.resolved()?.decision == .fallThrough)
        sub.send(Message(type: .deny, approvalId: "nope"))
        #expect(sub.resolved()?.reason == "stale")
    }

    @Test func approveTwiceSecondIsStale() throws {
        let rig = try Rig(policy: allowAll)
        let sub = try rig.subscribe()
        let hook = try rig.request(gradle)
        let p = try #require(sub.pending())
        sub.send(Message(type: .approve, command: gradle, approvalId: p.approvalId))
        #expect(sub.resolved()?.decision == .allow)
        sub.send(Message(type: .approve, command: gradle, approvalId: p.approvalId))
        #expect(sub.resolved()?.reason == "stale")
        #expect(hook.decision()?.decision == .allow)
        #expect(silence(hook) { $0.type == .approvalDecision }, "exactly one decision")
    }

    @Test func denyWireDecisionIsFallthroughAndDbRecordsDeny() throws {
        let sink = RecSink()
        let rig = try Rig(policy: allowAll, sink: sink)
        let sub = try rig.subscribe()
        let hook = try rig.request(gradle)
        let p = try #require(sub.pending())
        sub.send(Message(type: .deny, approvalId: p.approvalId))
        let r = try #require(sub.resolved())
        #expect(r.decision == .fallThrough && r.reason == "dismissed")
        #expect(hook.decision()?.decision == .fallThrough)
        #expect(waitUntil { sink.resolutions.contains { $0.id == p.approvalId && $0.decision == "deny" } })
        #expect(rig.daemon.state(of: "s1") == .waiting, "native prompt shows, session stays waiting")
    }

    @Test func timeoutFallsThroughReasonTimeout() throws {
        let sink = RecSink()
        let rig = try Rig(policy: allowAll, sink: sink, timeout: 0.6)
        let sub = try rig.subscribe()
        let hook = try rig.request(gradle)
        let p = try #require(sub.pending())
        let t0 = Date()
        let r = try #require(sub.resolved())
        #expect(r.reason == "timeout" && r.decision == .fallThrough && r.approvalId == p.approvalId)
        #expect(Date().timeIntervalSince(t0) < 2)
        #expect(hook.decision()?.decision == .fallThrough)
        #expect(waitUntil { sink.resolutions.contains { $0.id == p.approvalId && $0.decision == "fallthrough" } })
        #expect(rig.daemon.state(of: "s1") == .waiting)
        // a late approve is stale
        sub.send(Message(type: .approve, command: gradle, approvalId: p.approvalId))
        #expect(sub.resolved()?.reason == "stale")
    }

    @Test func holdIsShorterThanHookTimeout() {
        // wheelhouse-hook waits T = clamp(WHEELHOUSE_APPROVAL_TIMEOUT, 0.1...35) (default 30); wheelhoused holds max(0.5, T - 2)
        func h(_ raw: String?) -> TimeInterval { DaemonConfig.hold(forHookTimeout: raw) }
        #expect(h(nil) == 28 && h("30") == 28 && h("6") == 4 && h("35") == 33)
        #expect(h("100") == 33, "clamped to 35 first")
        #expect(h("1") == 0.5 && h("0.1") == 0.5 && h("0") == 0.5 && h("-5") == 0.5)
        #expect(h("garbage") == 28 && h("nan") == 28 && h("inf") == 28 && h("") == 28)
        for raw in [nil, "0.1", "1", "2.5", "6", "30", "35", "100"] {
            let t = min(max(raw.flatMap(Double.init) ?? 30, 0.1), 35)
            #expect(h(raw) <= max(t, 0.5), "wheelhoused must resolve no later than the hook gives up (T=\(t))")
            if t >= 2.5 { #expect(h(raw) <= t - 2 + 1e-9) }
        }
        #expect(DaemonConfig(socketPath: "/x").approvalTimeout == 28)
    }

    @Test func hookDisconnectResolvesHookGone() throws {
        let sink = RecSink()
        let rig = try Rig(policy: allowAll, sink: sink)
        let sub = try rig.subscribe()
        let hook = try rig.request(gradle)
        let p = try #require(sub.pending())
        hook.close()
        let r = try #require(sub.resolved())
        #expect(r.reason == "hookGone" && r.decision == .fallThrough && r.approvalId == p.approvalId)
        #expect(waitUntil { sink.resolutions.contains { $0.id == p.approvalId && $0.decision == "fallthrough" } })
        sub.send(Message(type: .approve, command: gradle, approvalId: p.approvalId))
        #expect(sub.resolved()?.reason == "stale", "approve after the hook is gone cannot allow")
    }

    @Test func newerRequestSupersedesOlder() throws {
        let sink = RecSink()
        let rig = try Rig(policy: allowAll, sink: sink)
        let sub = try rig.subscribe()
        let h1 = try rig.request("one")
        let p1 = try #require(sub.pending())
        let h2 = try rig.request("two")
        let r = try #require(sub.resolved())
        #expect(r.approvalId == p1.approvalId && r.reason == "superseded" && r.decision == .fallThrough)
        let p2 = try #require(sub.pending())
        #expect(p2.command == "two" && p2.approvalId != p1.approvalId)
        #expect(h1.decision()?.decision == .fallThrough)
        #expect(silence(h2) { $0.type == .approvalDecision }, "the newer one is still held")
        // other sessions are unaffected
        let h3 = try rig.request("three", session: "s2")
        let p3 = try #require(sub.pending())
        #expect(p3.sessionId == "s2")
        sub.send(Message(type: .approve, command: "two", approvalId: p2.approvalId))
        #expect(h2.decision()?.decision == .allow)
        _ = h3
    }

    @Test func userPromptSubmitSupersedes() throws {
        for ev in ["UserPromptSubmit", "Stop", "SessionEnd", "SessionStart"] {
            let rig = try Rig(policy: allowAll)
            let sub = try rig.subscribe()
            let hook = try rig.request(gradle)
            let p = try #require(sub.pending(), Comment(rawValue: ev))
            try rig.event(ev)
            let r = try #require(sub.resolved(), Comment(rawValue: ev))
            #expect(r.reason == "superseded" && r.approvalId == p.approvalId && r.decision == .fallThrough, "\(ev)")
            #expect(hook.decision()?.decision == .fallThrough, "\(ev)")
            // another session's event does not supersede
            let hook2 = try rig.request("two", session: "s2")
            let p2 = try #require(sub.pending())
            try rig.event(ev, session: "s1")
            #expect(silence(sub, 0.3) { $0.type == .approvalResolved && $0.approvalId == p2.approvalId }, "\(ev) for s1 must not touch s2")
            _ = hook2
        }
    }

    @Test func notificationDoesNotSupersede() throws {
        let rig = try Rig(policy: allowAll)
        let sub = try rig.subscribe()
        let hook = try rig.request(gradle)
        let p = try #require(sub.pending())
        let c = try Client.connect(path: rig.env.socket)   // the permission_prompt Notification arrives ~6 s into a wait
        c.send(Message(type: .event, sessionId: "s1",
                       payload: payloadJSON(hookPayload("Notification", ["message": "Claude needs your permission to use Bash", "notification_type": "permission_prompt"]))))
        usleep(200_000)
        #expect(silence(sub) { $0.type == .approvalResolved })
        #expect(silence(hook, 0.2) { $0.type == .approvalDecision })
        sub.send(Message(type: .approve, command: gradle, approvalId: p.approvalId))
        #expect(sub.resolved()?.decision == .allow)
        #expect(hook.decision()?.decision == .allow)
    }

    @Test func approveAndTimeoutRaceYieldsExactlyOneDecision() throws {
        let sink = RecSink()
        let rig = try Rig(policy: allowAll, sink: sink, timeout: 0.001)
        let sub = try rig.subscribe()
        var allowed = 0, timedOut = 0
        for i in 0..<200 {
            let hook = try rig.request("cmd\(i)")
            var id: String?
            while let m = sub.receive(timeout: 3) {   // wait for this iteration's pending, or its (already won) timeout
                if m.type == .approvalPending, m.command == "cmd\(i)" { id = m.approvalId; sub.send(Message(type: .approve, command: "cmd\(i)", approvalId: id)); break }
                if m.type == .approvalResolved, m.reason == "timeout" { break }
            }
            let d = try #require(hook.decision(timeout: 3), "iteration \(i): the hook always gets a decision")
            #expect(silence(hook, 0.03) { $0.type == .approvalDecision }, "iteration \(i): exactly one decision for the hook")
            // subscriber: collect all approvalResolved for this iteration (stale replies to our own late approve excluded)
            var finals = [Message]()
            while let m = sub.receive(timeout: 0.03) { if m.type == .approvalResolved, m.reason != "stale" { finals.append(m) } }
            if let id { finals = finals.filter { $0.approvalId == id } }
            if d.decision == .allow { allowed += 1 } else { timedOut += 1 }
            #expect(finals.count <= 1, "iteration \(i): subscribers see at most one resolution (saw \(finals.count))")
            if let f = finals.first { #expect(f.decision == d.decision, "iteration \(i): subscriber and hook agree") }
        }
        #expect(allowed + timedOut == 200)
        // DB side: no row resolved twice with different outcomes: one resolution per approval id
        let ids = sink.resolutions.map(\.id)
        #expect(Set(ids).count == ids.count, "each approval is resolved in the sink exactly once")
    }

    @Test func subscribeSnapshotCarriesExpiresAtAndCwd() throws {
        let rig = try Rig(policy: allowAll, timeout: 20)
        let live = try rig.subscribe()
        let before = Int(Date().timeIntervalSince1970)
        let hook = try rig.request(gradle, cwd: "/work/payments")
        let p = try #require(live.pending())
        #expect(p.cwd == "/work/payments" && p.tool == "Bash")
        let exp = try #require(p.expiresAt)
        #expect(exp >= before + 19 && exp <= before + 22, "expiresAt = now + hold")
        // a late subscriber gets the same facts in its snapshot
        let late = try Client.connect(path: rig.env.socket)
        late.send(Message(type: .subscribe))
        let snap = try #require(late.pending())
        #expect(snap.approvalId == p.approvalId && snap.command == gradle && snap.cwd == "/work/payments" && snap.tool == "Bash" && snap.expiresAt == exp)
        // resolved ones are not in a later snapshot
        live.send(Message(type: .approve, command: gradle, approvalId: p.approvalId))
        _ = hook.decision()
        let later = try Client.connect(path: rig.env.socket)
        later.send(Message(type: .subscribe))
        #expect(silence(later) { $0.type == .approvalPending })
    }

    @Test func wireFormatAdditiveFields() throws {
        let m = Message(type: .approvalPending, sessionId: "s", tool: "Bash", command: "c", cwd: "/w", approvalId: "a", expiresAt: 1234)
        let data = try JSONEncoder().encode(m)
        #expect(!String(decoding: data, as: UTF8.self).contains("\n"))
        #expect(try JSONDecoder().decode(Message.self, from: data) == m)
        // unknown fields from a newer peer are ignored
        let extra = #"{"type":"approvalResolved","approvalId":"a","decision":"fallthrough","reason":"timeout","somethingNew":7}"#
        let d = try JSONDecoder().decode(Message.self, from: Data(extra.utf8))
        #expect(d.reason == "timeout" && d.decision == .fallThrough)
    }

    @Test func unknownMessageTypesAndGarbageDoNotKillDaemon() throws {
        let rig = try Rig(policy: allowAll)
        let c = try Client.connect(path: rig.env.socket)
        c.send(Message(type: .stateChanged, sessionId: "s1", state: .idle))        // daemon->UI types sent to the daemon: ignored
        c.send(Message(type: .approvalResolved, approvalId: "x", decision: .allow))
        c.send(Message(type: .approvalDecision, decision: .allow))
        usleep(150_000)
        let sub = try rig.subscribe()
        let hook = try rig.request(gradle)
        let p = try #require(sub.pending(), "daemon still serves after unknown types")
        sub.send(Message(type: .approve, command: gradle, approvalId: p.approvalId))
        #expect(hook.decision()?.decision == .allow)
    }

    @Test func socketClientCannotAddRules() throws {
        // by design there is no addRule message: every MessageType is a known one, none mutates the allowlist
        let names = Set(["event", "approvalRequest", "approvalDecision", "subscribe", "stateChanged", "approvalPending", "approvalResolved", "approve", "deny"])
        #expect(Set([MessageType.event, .approvalRequest, .approvalDecision, .subscribe, .stateChanged, .approvalPending, .approvalResolved, .approve, .deny].map(\.rawValue)) == names)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(Message.self, from: Data(#"{"type":"addRule","command":"ls"}"#.utf8)) }
    }

    @Test func fromEnvIgnoresAllowlistWhenDbSet() {
        let withDB = DaemonConfig.fromEnv(["WHEELHOUSE_SOCKET": "/tmp/x", "WHEELHOUSE_DB": "/tmp/db", "WHEELHOUSE_ALLOWLIST": "/tmp/allow"])
        #expect(withDB.allowlistPath == nil)
        let without = DaemonConfig.fromEnv(["WHEELHOUSE_SOCKET": "/tmp/x", "WHEELHOUSE_ALLOWLIST": "/tmp/allow"])
        #expect(without.allowlistPath == "/tmp/allow")
        #expect(DaemonConfig.fromEnv(["WHEELHOUSE_SOCKET": "/tmp/x", "WHEELHOUSE_DB": "", "WHEELHOUSE_ALLOWLIST": "/tmp/allow"]).allowlistPath == "/tmp/allow")
        #expect(DaemonConfig.fromEnv(["WHEELHOUSE_SOCKET": "/tmp/x", "WHEELHOUSE_APPROVAL_TIMEOUT": "6"]).approvalTimeout == 4)
    }
}
