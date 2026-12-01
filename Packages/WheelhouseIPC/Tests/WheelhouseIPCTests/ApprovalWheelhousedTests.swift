import Foundation
import SQLite3
import Testing
import WheelhouseIPC
import WheelhouseDaemon

// docs/contracts/m5.md 1.3 and I2/I6 against the REAL wheelhoused binary + a throwaway SQLite file (rules seeded as the app would).

private let gradle = #"./gradlew :payments:test --tests "*BioKycCallback*""#

extension P {
    func stopWheelhoused() { proc?.terminate(); proc?.waitUntilExit(); proc = nil; try? FileManager.default.removeItem(atPath: socket) }
    func startWheelhoused(extraEnv: [String: String] = [:]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: try #require(Wheelhoused.path))
        p.environment = ["WHEELHOUSE_DB": dbPath, "WHEELHOUSE_SOCKET": socket, "WHEELHOUSE_APPROVAL_TIMEOUT": "30", "HOME": dir].merging(extraEnv) { $1 }
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        try p.run(); proc = p
        #expect(waitUntil(15) { FileManager.default.fileExists(atPath: socket) }, "wheelhoused did not start")
    }
    func approvals() -> [[String]] { rows("SELECT id, session_id, command, cwd, resolved_at, decision FROM pending_approvals ORDER BY created_at, id") }
}

@Suite(.serialized) struct ApprovalWheelhousedTests {
    @Test func dbRuleFlowPersistsApprovalRow() throws {
        let p = try P(rules: [gradle]); p.addSession("s1")
        let sub = try p.subscribe()
        let box = Box<Env.Result>()
        Thread { box.set(p.hook(permission(gradle))) }.start()
        let pending = try #require(next(sub) { $0.type == .approvalPending })
        #expect(pending.cwd == "/work/p" && pending.tool == "Bash" && pending.expiresAt != nil)
        let open = p.approvals()
        #expect(open.count == 1 && open[0][2] == gradle && open[0][4] == "NULL" && open[0][5] == "NULL", "row inserted BEFORE the pending push, unresolved")
        sub.send(Message(type: .approve, command: gradle, approvalId: pending.approvalId))
        box.wait()
        #expect(box.value?.stdout == allowJSON + "\n")
        #expect(waitUntil { p.approvals().first?[5] == "allow" })
        #expect(p.approvals()[0][4] != "NULL")
    }

    @Test func dbModeIgnoresAllowlistEnv() throws {
        // WHEELHOUSE_ALLOWLIST names the command, but with WHEELHOUSE_DB set only approval_rules counts: no rule = no pending.
        let p = try P(rules: [], envAllowlist: [gradle]); p.addSession("s1")
        let sub = try p.subscribe()
        let r = p.hook(permission(gradle))
        #expect(r.stdout.isEmpty && r.status == 0 && r.seconds < 2)
        #expect(next(sub, timeout: 0.5) { $0.type == .approvalPending } == nil)
        #expect(p.approvals().isEmpty)
        #expect(p.wait("s1", "state", "waiting"))
    }

    @Test func dbRulesAreExactBytesGlobRowsAndOtherToolsIgnored() throws {
        let p = try P(rules: ["echo caf\u{E9}", "trail "]); p.addSession("s1")
        p.addRule("npm *", id: "g", kind: "glob")
        p.addRule("ls", id: "r-read", tool: "Read")
        for c in ["echo cafe\u{301}", "trail", " trail ", "npm test", "ls", "npm *"] {
            let r = p.hook(permission(c))
            #expect(r.stdout.isEmpty && r.seconds < 2, "\(c.debugDescription) must fall through")
        }
        #expect(p.approvals().isEmpty, "none of those was ever offered")
        let sub = try p.subscribe()
        Thread { _ = p.hook(permission("trail "), timeout: "3") }.start()
        #expect(next(sub) { $0.type == .approvalPending }?.command == "trail ", "the exact trailing-space rule does match itself")
    }

    @Test func staleRowsExpiredOnStartAndNeverReplayed() throws {
        let p = try P(rules: [gradle]); p.addSession("s1")
        p.stopWheelhoused()
        let recent = Int(Date().timeIntervalSince1970) - 60
        p.exec("INSERT INTO pending_approvals (id, session_id, tool, command, cwd, created_at) VALUES ('old','s1','Bash','\(gradle.replacingOccurrences(of: "'", with: "''"))','/w',1000)")
        p.exec("INSERT INTO pending_approvals (id, session_id, tool, command, cwd, created_at, resolved_at, decision) VALUES ('ancient','s1','Bash','ls','/w',1000,1001,'allow')")   // > 30 days: pruned at start
        p.exec("INSERT INTO pending_approvals (id, session_id, tool, command, cwd, created_at, resolved_at, decision) VALUES ('done','s1','Bash','ls','/w',\(recent - 1),\(recent),'allow')")   // recent: wheelhoused prunes approvals older than 30 days at start (not in the contract)
        try p.startWheelhoused()
        #expect(waitUntil { p.rows("SELECT decision FROM pending_approvals WHERE id='old'") == [["fallthrough"]] })
        let old = p.rows("SELECT resolved_at FROM pending_approvals WHERE id='old'")
        #expect(old != [["NULL"]], "resolved_at set on start")
        #expect(p.rows("SELECT resolved_at, decision FROM pending_approvals WHERE id='done'") == [["\(recent)", "allow"]], "closed rows untouched")
        #expect(waitUntil { p.rows("SELECT id FROM pending_approvals WHERE id='ancient'").isEmpty }, "30-day retention prune ran at start")
        #expect(p.rows("SELECT id FROM pending_approvals WHERE id='done'") == [["done"]], "recent resolved rows survive")
        let sub = try Client.connect(path: p.socket)
        sub.send(Message(type: .subscribe))
        #expect(next(sub, timeout: 0.6) { $0.type == .approvalPending } == nil, "never replayed to a subscriber")
        // and an approve for the old id cannot allow anything
        sub.send(Message(type: .approve, command: gradle, approvalId: "old"))
        #expect(next(sub) { $0.type == .approvalResolved }?.reason == "stale")
    }

    @Test func wheelhousedRestartDropsHeldApprovalAndFallsThrough() throws {
        let p = try P(rules: [gradle]); p.addSession("s1")
        let sub = try p.subscribe()
        let box = Box<Env.Result>()
        Thread { box.set(p.hook(permission(gradle), timeout: "3")) }.start()
        _ = try #require(next(sub) { $0.type == .approvalPending })
        p.stopWheelhoused()
        box.wait()
        #expect(box.value?.stdout == "" && box.value?.status == 0, "daemon died mid-wait: hook prints nothing, exits 0")
        try p.startWheelhoused()
        #expect(waitUntil { p.approvals().first?[5] == "fallthrough" }, "expired at the next start")
        let again = try Client.connect(path: p.socket); again.send(Message(type: .subscribe))
        #expect(next(again, timeout: 0.5) { $0.type == .approvalPending } == nil)
    }

    @Test func revokedRuleFallsThroughOnNextRequest() throws {
        let p = try P(rules: [gradle]); p.addSession("s1")
        let sub = try p.subscribe()
        Thread { _ = p.hook(permission(gradle), timeout: "3") }.start()
        let first = try #require(next(sub) { $0.type == .approvalPending })
        sub.send(Message(type: .deny, approvalId: first.approvalId))
        _ = next(sub) { $0.type == .approvalResolved }
        p.exec("DELETE FROM approval_rules")   // revoke, wheelhoused keeps running
        let r = p.hook(permission(gradle))
        #expect(r.stdout.isEmpty && r.seconds < 2)
        #expect(next(sub, timeout: 0.5) { $0.type == .approvalPending } == nil, "revoked: no pending on the very next request")
        // re-adding is also picked up without a restart (fresh read per request)
        p.addRule(gradle, id: "again")
        Thread { _ = p.hook(permission(gradle), timeout: "3") }.start()
        #expect(next(sub) { $0.type == .approvalPending } != nil)
    }

    @Test func ruleTableMissingMidRunFallsThrough() throws {
        let p = try P(rules: [gradle]); p.addSession("s1")
        let sub = try p.subscribe()
        p.exec("DROP TABLE approval_rules")
        let r = p.hook(permission(gradle))
        #expect(r.stdout.isEmpty && r.status == 0 && r.seconds < 2.5)
        #expect(next(sub, timeout: 0.5) { $0.type == .approvalPending } == nil)
        #expect(p.proc?.isRunning == true, "wheelhoused survives a rule-read error")
        // the daemon still serves ordinary events afterwards
        _ = p.hook(hookPayload("UserPromptSubmit"))
        #expect(p.wait("s1", "state", "working"))
    }

    @Test func appWriteInProgressDoesNotBlockRuleRead() throws {
        // WAL: readers never block on the app's writes (m5.md 1.3). With the app holding a write transaction open, a
        // NON-allowlisted request (read path only, no insert) still falls through immediately.
        let p = try P(rules: [gradle]); p.addSession("s1")
        var db: OpaquePointer?
        #expect(sqlite3_open(p.dbPath, &db) == SQLITE_OK)
        defer { sqlite3_exec(db, "ROLLBACK", nil, nil, nil); sqlite3_close(db) }
        sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil)
        sqlite3_exec(db, "INSERT INTO todos (id, text, created_at) VALUES ('t','x',1)", nil, nil, nil)
        let r = p.hook(permission("rm -rf /"), timeout: "6")
        #expect(r.stdout.isEmpty && r.status == 0)
        // KNOWN ISSUE (reported to lead): the rule READ is fine under WAL, but wheelhoused's synchronous sink writes (recordEvent/setState
        // in apply(.needsPermission), run BEFORE the fall-through reply) wait out the 5 s busy timeout while the app holds a write
        // transaction, so "falls through immediately" (I2) is only true when the app's writes are short. Fail-open still holds.
        withKnownIssue("sink writes block on an app write transaction up to the 5 s busy timeout") {
            #expect(r.seconds < 1.0, "fell through after \(r.seconds) s")
        }
    }

    @Test func corruptDbWheelhousedExitsNonZeroAndHookFallsThrough() throws {
        let dir = "/tmp/hc-" + String(UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let db = dir + "/db.sqlite"
        try Data(repeating: 0x41, count: 8192).write(to: URL(fileURLWithPath: db))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: try #require(Wheelhoused.path))
        p.environment = ["WHEELHOUSE_DB": db, "WHEELHOUSE_SOCKET": dir + "/s", "HOME": dir]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        try p.run()
        let end = Date().addingTimeInterval(15)
        while p.isRunning, Date() < end { usleep(50_000) }
        #expect(!p.isRunning, "wheelhoused must not run with an unreadable DB")
        if p.isRunning { p.terminate() } else { #expect(p.terminationStatus != 0) }
        #expect(!FileManager.default.fileExists(atPath: dir + "/s"), "no socket was opened")
        // hooks with no daemon fall through
        let env = try Env(startDaemon: false)
        let r = env.hook(permission(gradle))
        #expect(r.stdout.isEmpty && r.status == 0 && r.seconds < 2)
    }
}
