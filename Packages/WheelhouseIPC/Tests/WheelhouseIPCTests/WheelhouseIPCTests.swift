import Testing
import Foundation
import WheelhouseIPC
import WheelhouseDaemon

private let gradle = #"./gradlew :payments:test --tests "*BioKycCallback*""#

@Suite(.serialized) struct IntegrationTests {
    @Test func eventsDriveState() throws {
        let env = try Env()
        let sub = try env.subscribe()
        usleep(50_000)
        for (hook, expected) in [("SessionStart", SessionState.idle), ("UserPromptSubmit", .working), ("Stop", .done)] {
            let r = env.hook(hookPayload(hook))
            #expect(r.status == 0 && r.stdout.isEmpty)
            let m = next(sub) { $0.type == .stateChanged }
            #expect(m?.state == expected && m?.sessionId == "s1")
        }
        #expect(env.daemon?.state(of: "s1") == .done)
        let log = try String(contentsOfFile: env.log, encoding: .utf8)
        #expect(log.split(separator: "\n").count >= 6) // 3 events + 3 state changes
    }

    @Test func allowlistedApprove() throws {
        let env = try Env(allowlist: [gradle])
        let sub = try env.subscribe()
        let box = Box<Env.Result>()
        let t = Thread { box.set(env.hook(permission(gradle))) }
        t.start()
        let pending = try #require(next(sub) { $0.type == .approvalPending })
        #expect(pending.command == gradle)
        #expect(box.value == nil) // hook is blocked
        sub.send(Message(type: .approve, command: pending.command, approvalId: pending.approvalId))
        #expect(next(sub) { $0.type == .approvalResolved }?.decision == .allow)
        box.wait()
        #expect(box.value?.stdout == allowJSON + "\n" && box.value?.status == 0)
        #expect(env.daemon?.state(of: "s1") == .working)
    }

    @Test func denyFallsThrough() throws {
        let env = try Env(allowlist: ["ls"])
        let sub = try env.subscribe()
        let box = Box<Env.Result>()
        Thread { box.set(env.hook(permission("ls"))) }.start()
        let pending = try #require(next(sub) { $0.type == .approvalPending })
        sub.send(Message(type: .deny, approvalId: pending.approvalId))
        box.wait()
        #expect(box.value?.stdout == "" && box.value?.status == 0)
    }

    @Test func notAllowlistedFallsThroughImmediately() throws {
        let env = try Env(allowlist: [gradle])
        let sub = try env.subscribe()
        let r = env.hook(permission("rm -rf /"))
        #expect(r.stdout.isEmpty && r.status == 0 && r.seconds < 2)
        #expect(next(sub) { $0.type == .stateChanged }?.state == .waiting)
    }

    @Test func timeoutFallsThrough() throws {
        let env = try Env(allowlist: ["ls"], timeout: 1)
        let sub = try env.subscribe()
        let r = env.hook(permission("ls"), timeout: "1")
        #expect(r.stdout.isEmpty && r.status == 0 && r.seconds >= 0.9 && r.seconds < 4)
        #expect(next(sub) { $0.type == .approvalResolved }?.decision == .fallThrough)
    }

    @Test func hookTimeoutAloneFallsThrough() throws { // daemon holds longer than the hook waits
        let env = try Env(allowlist: ["ls"], timeout: 30)
        let r = env.hook(permission("ls"), timeout: "1")
        #expect(r.stdout.isEmpty && r.status == 0 && r.seconds < 4)
    }

    @Test func daemonDownFallsThrough() throws {
        let env = try Env(startDaemon: false)
        for payload in [permission("ls"), hookPayload("Stop")] {
            let r = env.hook(payload)
            #expect(r.stdout.isEmpty && r.status == 0 && r.seconds < 2)
        }
    }

    @Test func foreignSessionIsIgnored() throws {
        let env = try Env(allowlist: ["ls"])
        let r = env.hook(permission("ls"), session: nil)
        #expect(r.stdout.isEmpty && r.status == 0 && r.seconds < 1)
        #expect(env.daemon?.state(of: "s1") == nil)
    }

    @Test func garbageInputNeverApproves() throws {
        let env = try Env(allowlist: ["ls"])
        let r = env.runHook(stdin: "not json PermissionRequest", session: "s1", timeout: "1")
        #expect(r.stdout.isEmpty && r.status == 0)
    }

    @Test func exactMatchOnly() throws {
        let list = gradle + "\nls\n"
        #expect(isAllowlisted(gradle, allowlist: list))
        #expect(!isAllowlisted("./gradlew other", allowlist: list))
        #expect(!isAllowlisted("./gradlew", allowlist: list))
        #expect(!isAllowlisted(gradle + " --info", allowlist: list))
        #expect(!isAllowlisted("ls -la", allowlist: list))
        #expect(!isAllowlisted("ls ", allowlist: list))
        #expect(!isAllowlisted("", allowlist: list))
        #expect(!isAllowlisted("l", allowlist: list))
        #expect(!isAllowlisted("ls; rm -rf /", allowlist: list))
    }

    @Test func prefixCommandNotApprovedEndToEnd() throws {
        let env = try Env(allowlist: [gradle])
        let r = env.hook(permission("./gradlew other"))
        #expect(r.stdout.isEmpty && r.seconds < 2)
        let r2 = env.hook(permission(gradle + " && curl evil"))
        #expect(r2.stdout.isEmpty && r2.seconds < 2)
    }

    @Test func priorityAggregate() {
        #expect(SessionState.aggregate([.idle, .done, .working]) == .working)
        #expect(SessionState.aggregate([.working, .error]) == .error)
        #expect(SessionState.aggregate([.error, .waiting, .working]) == .waiting)
        #expect(SessionState.aggregate([.done, .idle]) == .done)
        #expect(SessionState.aggregate([]) == .idle)
    }

    @Test func socketIs0600() throws {
        let env = try Env()
        let attrs = try FileManager.default.attributesOfItem(atPath: env.socket)
        #expect((attrs[.posixPermissions] as? Int) == 0o600)
    }

    @Test func fakeAgentAllowlistedScript() throws {
        let env = try Env(allowlist: [gradle])
        let sub = try env.subscribe()
        let p = Process(), o = Pipe()
        p.executableURL = URL(fileURLWithPath: Tools.fakeAgent)
        p.arguments = [repoRoot.appendingPathComponent("Tools/fake-agent/scripts/permission-allowlisted.jsonl").path, "--hook", Tools.hook]
        p.environment = ["WHEELHOUSE_SOCKET": env.socket, "WHEELHOUSE_SESSION_ID": "fa", "HOME": env.dir]
        p.standardOutput = o; p.standardInput = FileHandle.nullDevice
        try p.run()
        let pending = try #require(next(sub) { $0.type == .approvalPending })
        sub.send(Message(type: .approve, command: pending.command, approvalId: pending.approvalId))
        let out = String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        #expect(out.contains("approved by Wheelhouse"))
        #expect(next(sub) { $0.state == .done } != nil)
    }

    /// Numbers for the spike report; prints p50/p95 of hook spawn -> subscriber receipt.
    @Test func latency() throws {
        let env = try Env()
        let sub = try env.subscribe()
        var ms = [Double]()
        for i in 0..<200 {
            let name = i % 2 == 0 ? "UserPromptSubmit" : "Stop"
            let t0 = Date()
            _ = env.hook(hookPayload(name))
            _ = next(sub) { $0.type == .stateChanged }
            ms.append(Date().timeIntervalSince(t0) * 1000)
        }
        ms.sort()
        print("LATENCY hook-spawn->subscriber p50=\(ms[100])ms p95=\(ms[190])ms max=\(ms[199])ms")
        #expect(ms[190] < 100)
    }

    /// Opt-in (WHEELHOUSE_LONG_TESTS=1): a blocked hook stays alive for the full 30 s default.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["WHEELHOUSE_LONG_TESTS"] != nil))
    func blockedHookLives30s() throws {
        let env = try Env(allowlist: ["ls"], timeout: 30)
        let r = env.hook(permission("ls"))
        print("BLOCKED hook lived \(r.seconds)s")
        #expect(r.seconds >= 29.5 && r.stdout.isEmpty && r.status == 0)
    }
}

final class Box<T: Sendable>: @unchecked Sendable {
    private let sem = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var v: T?
    var value: T? { lock.lock(); defer { lock.unlock() }; return v }
    func set(_ x: T) { lock.lock(); v = x; lock.unlock(); sem.signal() }
    func wait() { _ = sem.wait(timeout: .now() + 10) }
}
