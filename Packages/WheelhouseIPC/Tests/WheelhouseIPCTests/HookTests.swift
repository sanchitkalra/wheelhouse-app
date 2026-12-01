import Foundation
import Testing
import WheelhouseIPC

// docs/contracts/m5.md 1.5 + I5: wheelhouse-hook against scripted fake daemons. Nothing here uses a real agent.

private func hook(socket: String, timeout: String?, payload: [String: Any] = permission("ls"), stdin: String? = nil, session: String? = "s1") -> Env.Result {
    // Env(startDaemon: false) only supplies runHook plumbing; point it at our socket.
    let env = try! Env(startDaemon: false)   // tests may force-unwrap
    return HookRunner.run(env: env, socket: socket, timeout: timeout, stdin: stdin ?? payloadJSON(payload), session: session)
}

enum HookRunner {
    static func run(env: Env, socket: String, timeout: String?, stdin: String, session: String?) -> Env.Result {
        let p = Process(), i = Pipe(), o = Pipe()
        p.executableURL = URL(fileURLWithPath: Tools.hook); p.standardInput = i; p.standardOutput = o
        var e = ["WHEELHOUSE_SOCKET": socket, "HOME": env.dir]
        if let session { e["WHEELHOUSE_SESSION_ID"] = session }
        if let timeout { e["WHEELHOUSE_APPROVAL_TIMEOUT"] = timeout }
        p.environment = e
        let t0 = Date()
        try? p.run()
        i.fileHandleForWriting.write(Data(stdin.utf8)); try? i.fileHandleForWriting.close()
        let out = o.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return .init(stdout: String(decoding: out, as: UTF8.self), status: p.terminationStatus, seconds: Date().timeIntervalSince(t0))
    }
}

private func reply(_ s: String) -> [UInt8] { Array(s.utf8) }

@Suite(.serialized) struct HookTests {
    @Test func hookTimeoutHonoured() throws {
        // a daemon that accepts and never replies: the hook ends at its deadline, prints nothing, exits 0
        let s = try FakeServer(reply: nil, hold: 6)
        let r = hook(socket: s.path, timeout: "1")
        #expect(r.stdout.isEmpty && r.status == 0)
        #expect(r.seconds >= 0.9 && r.seconds < 2.5, "waited ~1 s (took \(r.seconds))")
        // clamp low: 0, negative and 0.05 all become 0.1 s, never "wait forever" or "return instantly with garbage"
        for t in ["0", "-3", "0.05"] {
            let s2 = try FakeServer(reply: nil, hold: 3)
            let r2 = hook(socket: s2.path, timeout: t)
            #expect(r2.stdout.isEmpty && r2.status == 0 && r2.seconds < 1.5, "T=\(t) took \(r2.seconds)")
        }
        // unparseable falls back to the 30 s default: not asserted by waiting; only that a quick reply still works
        let s3 = try FakeServer(reply: reply(#"{"type":"approvalDecision","decision":"fallthrough"}"# + "\n"))
        #expect(hook(socket: s3.path, timeout: "abc").seconds < 2)
    }

    @Test func hookDaemonDownPrintsNothing() throws {
        let env = try Env(startDaemon: false)
        let r = HookRunner.run(env: env, socket: env.socket, timeout: "2", stdin: payloadJSON(permission("ls")), session: "s1")   // no socket file
        #expect(r.stdout.isEmpty && r.status == 0 && r.seconds < 1.5)
        // a stale socket file with nobody listening
        FileManager.default.createFile(atPath: env.socket, contents: Data())
        let r2 = HookRunner.run(env: env, socket: env.socket, timeout: "2", stdin: payloadJSON(permission("ls")), session: "s1")
        #expect(r2.stdout.isEmpty && r2.status == 0 && r2.seconds < 1.5)
        // a path that is too long for sockaddr_un
        let r3 = HookRunner.run(env: env, socket: "/tmp/" + String(repeating: "x", count: 200), timeout: "2", stdin: payloadJSON(permission("ls")), session: "s1")
        #expect(r3.stdout.isEmpty && r3.status == 0)
    }

    @Test func hookGarbageReplyPrintsNothing() throws {
        let bad: [(String, [UInt8])] = [
            ("garbage", reply("not json at all\n")),
            ("empty line", reply("\n")),
            ("truncated allow, no newline", reply(#"{"type":"approvalDecision","decision":"allow""#)),
            ("allow cut mid-token", reply(#"{"type":"approvalDecision","decision":"all"#)),
            ("fallthrough", reply(#"{"type":"approvalDecision","decision":"fallthrough"}"# + "\n")),
            ("deny", reply(#"{"type":"approvalDecision","decision":"deny"}"# + "\n")),
            ("wrong type with allow", reply(#"{"type":"stateChanged","decision":"allow"}"# + "\n")),
            ("allow only inside a string", reply(#"{"type":"approvalDecision","decision":"fallthrough","reason":"\"decision\":\"allow\""}"# + "\n")),
            ("binary", [0xFF, 0xFE, 0x00, 0x01, 0x0A]),
            ("immediate EOF", []),
        ]
        for (name, bytes) in bad {
            let s = try FakeServer(reply: bytes.isEmpty ? nil : bytes, hold: bytes.isEmpty || !bytes.contains(10) ? 1 : 0, closeImmediately: bytes.isEmpty)
            let r = hook(socket: s.path, timeout: "2")
            #expect(r.stdout.isEmpty && r.status == 0, "\(name): must print nothing (got \(r.stdout.debugDescription))")
        }
    }

    @Test func hookAllowPrintsExactJSON() throws {
        let s = try FakeServer(reply: reply(#"{"type":"approvalDecision","sessionId":"s1","approvalId":"a","decision":"allow"}"# + "\n"))
        let r = hook(socket: s.path, timeout: "5")
        #expect(r.stdout == allowJSON + "\n" && r.status == 0)
        #expect(r.seconds < 2)
        // only a PermissionRequest ever waits for / prints a decision: other events never print even on an allow reply
        let s2 = try FakeServer(reply: reply(#"{"type":"approvalDecision","decision":"allow"}"# + "\n"))
        let r2 = hook(socket: s2.path, timeout: "2", payload: hookPayload("Stop"))
        #expect(r2.stdout.isEmpty && r2.status == 0)
    }

    @Test func hookExitCodeAlwaysZero() throws {
        let env = try Env(startDaemon: false)
        func run(_ stdin: String, session: String? = "s1", socket: String? = nil, t: String? = "1") -> Int32 {
            HookRunner.run(env: env, socket: socket ?? env.socket, timeout: t, stdin: stdin, session: session).status
        }
        #expect(run("") == 0)
        #expect(run("{}") == 0)
        #expect(run("garbage \u{0}\u{1}") == 0)
        #expect(run(payloadJSON(permission("ls")), session: nil) == 0)
        #expect(run(payloadJSON(permission("ls")), session: "") == 0)
        #expect(run(payloadJSON(permission("ls"))) == 0, "daemon down")
        let close = try FakeServer(reply: nil, closeImmediately: true)
        #expect(run(payloadJSON(permission("ls")), socket: close.path) == 0, "peer closes at once")
        let bigCmd = String(repeating: "x", count: 200_000)
        let eof = try FakeServer(reply: reply(#"{"type":"appr"#))
        #expect(run(payloadJSON(permission(bigCmd)), socket: eof.path) == 0, "huge payload + truncated reply")
    }

    @Test func hookInspectsOnlyTheFirstReplyLine() throws {
        let allow = #"{"type":"approvalDecision","decision":"allow"}"#, fall = #"{"type":"approvalDecision","decision":"fallthrough"}"#
        let cases: [(String, String, Bool)] = [
            ("fallthrough then allow", fall + "\n" + allow + "\n", false),
            ("garbage then allow", "nope\n" + allow + "\n", false),
            ("allow then fallthrough", allow + "\n" + fall + "\n", true),
            ("allow then garbage", allow + "\nxxxx\n", true),
        ]
        for (name, bytes, prints) in cases {
            let s = try FakeServer(reply: reply(bytes))
            let r = hook(socket: s.path, timeout: "3")
            #expect(r.status == 0 && (r.stdout == allowJSON + "\n") == prints, Comment(rawValue: "\(name): got \(r.stdout.debugDescription)"))
            if !prints { #expect(r.stdout.isEmpty, Comment(rawValue: name)) }
        }
    }

    /// m5.md 1.5: "A reply that is not valid ... prints nothing". The hook matches substrings, so an invalid first line that merely
    /// contains an allow-shaped object still prints allow. (Reported; the daemon never sends such a line.)
    @Test func invalidJSONLineContainingAnAllowObjectPrintsNothing() throws {
        let line = #"{"type":"approvalDecision","decision":"fallthrough"}{"type":"approvalDecision","decision":"allow"}"# + "\n"
        let s = try FakeServer(reply: reply(line))
        let r = hook(socket: s.path, timeout: "3")
        #expect(r.status == 0 && r.stdout.isEmpty, "got \(r.stdout.debugDescription)")
    }

    @Test func hookSendsApprovalRequestForPermissionOnlyWithSessionId() throws {
        // foreign sessions (no WHEELHOUSE_SESSION_ID) never talk to the daemon: a listening server must see no connection payload
        let rig = try Rig(policy: ClosurePolicy { _, _ in true })
        let sub = try rig.subscribe()
        let r = HookRunner.run(env: rig.env, socket: rig.env.socket, timeout: "2", stdin: payloadJSON(permission("ls")), session: nil)
        #expect(r.stdout.isEmpty && r.status == 0 && r.seconds < 1)
        #expect(sub.receive(timeout: 0.4) == nil)
    }
}
