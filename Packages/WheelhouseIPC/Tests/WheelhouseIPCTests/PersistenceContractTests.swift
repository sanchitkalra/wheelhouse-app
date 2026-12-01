import Foundation
import SQLite3
import Testing
import WheelhouseIPC
import WheelhouseDaemon

// Acceptance tests for docs/contracts/m3.md "wheelhoused persistence". Black-box: the real `wheelhoused` binary (WHEELHOUSE_DB + WHEELHOUSE_SOCKET),
// the real compiled wheelhouse-hook, a throwaway SQLite file seeded/inspected through raw sqlite3. No agent, no network.
// wheelhoused is taken from $WHEELHOUSE_WHEELHOUSED, else built once with `xcodebuild -target wheelhoused` into a temp dir.

enum Wheelhoused {
    static let path: String? = {
        if let p = ProcessInfo.processInfo.environment["WHEELHOUSE_WHEELHOUSED"], FileManager.default.isExecutableFile(atPath: p) { return p }
        let derived = repoRoot.appendingPathComponent(".build/xcode/Build/Products/Debug/wheelhoused").path
        let out = NSTemporaryDirectory() + "wheelhoused-build-\(getpid())"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcodebuild")
        p.currentDirectoryURL = repoRoot
        p.arguments = ["-project", "Wheelhouse.xcodeproj", "-target", "wheelhoused", "-configuration", "Debug", "SYMROOT=\(out)/sym", "OBJROOT=\(out)/obj", "build"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
        let built = out + "/sym/Debug/wheelhoused"
        if FileManager.default.isExecutableFile(atPath: built) { return built }
        return FileManager.default.isExecutableFile(atPath: derived) ? derived : nil
    }()
}

final class P: @unchecked Sendable {
    let dir = "/tmp/hp-" + String(UUID().uuidString.prefix(8))
    var socket: String { dir + "/s" }
    var dbPath: String { dir + "/db.sqlite" }
    var proc: Process?

    /// `rules` are seeded into the DB `approval_rules` table (m5.md 1.3: the only allowlist source with WHEELHOUSE_DB).
    /// `envAllowlist` is the legacy WHEELHOUSE_ALLOWLIST file, which wheelhoused must IGNORE in DB mode.
    init(rules: [String] = [], envAllowlist: [String] = [], approvalTimeout: String = "30") throws {
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try envAllowlist.joined(separator: "\n").write(toFile: dir + "/allow", atomically: true, encoding: .utf8)
        let bin = try #require(Wheelhoused.path, "could not locate or build wheelhoused")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.environment = ["WHEELHOUSE_DB": dbPath, "WHEELHOUSE_SOCKET": socket, "WHEELHOUSE_ALLOWLIST": dir + "/allow",
                         "WHEELHOUSE_APPROVAL_TIMEOUT": approvalTimeout, "HOME": dir]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        try p.run(); proc = p
        let end = Date().addingTimeInterval(20)
        while Date() < end, !(FileManager.default.fileExists(atPath: socket) && !rows("SELECT name FROM sqlite_master WHERE name='sessions'").isEmpty) {
            usleep(50_000)
        }
        try #require(FileManager.default.fileExists(atPath: socket), "wheelhoused did not start")
        exec("INSERT INTO repos VALUES ('r1','repo','/code/repo',1000)")
        exec("INSERT INTO projects (id,repo_id,name,status,created_at,last_active_at) VALUES ('p1','r1','P','live',1000,1000)")
        for (i, r) in rules.enumerated() { addRule(r, id: "rule\(i)") }
    }
    deinit { proc?.terminate(); proc?.waitUntilExit(); try? FileManager.default.removeItem(atPath: dir) }

    func addSession(_ id: String, title: String = "Claude Code", state: String = "idle") {
        exec("INSERT INTO sessions (id,project_id,agent,title,cwd,state,started_at) VALUES ('\(id)','p1','claude','\(title)','/tmp','\(state)',1000)")
    }
    func exec(_ sql: String) {
        var db: OpaquePointer?
        guard sqlite3_open(dbPath, &db) == SQLITE_OK else { return }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 5000)
        var err: UnsafeMutablePointer<CChar>?
        sqlite3_exec(db, sql, nil, nil, &err)
    }
    func rows(_ sql: String) -> [[String]] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 5000)
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(st) }
        var out: [[String]] = []
        while sqlite3_step(st) == SQLITE_ROW {
            out.append((0..<sqlite3_column_count(st)).map { sqlite3_column_text(st, $0).map { String(cString: $0) } ?? "NULL" })
        }
        return out
    }
    /// Same row `WheelhouseStore.addApprovalRule` writes (WheelhouseIPC cannot depend on WheelhouseCore): Bash / exact / raw command.
    func addRule(_ command: String, id: String, kind: String = "exact", tool: String = "Bash") {
        exec("INSERT OR IGNORE INTO approval_rules (id,tool,pattern_kind,pattern,created_at) VALUES ('\(id)','\(tool)','\(kind)','\(command.replacingOccurrences(of: "'", with: "''"))',1000)")
    }
    func col(_ id: String, _ c: String) -> String? { rows("SELECT \(c) FROM sessions WHERE id='\(id)'").first?.first }
    /// Waits for a column to equal `v`.
    func wait(_ id: String, _ c: String, _ v: String, _ secs: Double = 5) -> Bool {
        let end = Date().addingTimeInterval(secs)
        while Date() < end { if col(id, c) == v { return true }; usleep(30_000) }
        return col(id, c) == v
    }
    func eventCount(_ id: String? = nil) -> Int {
        Int(rows("SELECT count(*) FROM session_events" + (id.map { " WHERE session_id='\($0)'" } ?? "")).first?.first ?? "") ?? -1
    }

    func subscribe() throws -> Connection {
        let c = try Client.connect(path: socket)
        c.send(Message(type: .subscribe))
        usleep(300_000)
        while c.receive(timeout: 0.1) != nil {} // drop the initial snapshot
        return c
    }
    @discardableResult func hook(_ payload: [String: Any], session: String = "s1", timeout: String? = nil) -> Env.Result {
        let json = String(decoding: (try? JSONSerialization.data(withJSONObject: payload)) ?? Data(), as: UTF8.self)
        let p = Process(), i = Pipe(), o = Pipe()
        p.executableURL = URL(fileURLWithPath: Tools.hook); p.standardInput = i; p.standardOutput = o
        var e = ["WHEELHOUSE_SOCKET": socket, "HOME": dir, "WHEELHOUSE_SESSION_ID": session]
        if let timeout { e["WHEELHOUSE_APPROVAL_TIMEOUT"] = timeout }
        p.environment = e
        let t0 = Date()
        try? p.run()
        i.fileHandleForWriting.write(Data(json.utf8)); try? i.fileHandleForWriting.close()
        let out = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return .init(stdout: String(decoding: out, as: UTF8.self), status: p.terminationStatus, seconds: Date().timeIntervalSince(t0))
    }
}

func notification(_ type: String, _ msg: String) -> [String: Any] {
    hookPayload("Notification", ["message": msg, "notification_type": type])
}

@Suite(.serialized) struct PersistenceContractTests {

    @Test func eventsDriveStateRowAndRecordEvents() throws {
        let p = try P(); p.addSession("s1")
        p.hook(hookPayload("SessionStart", ["session_id": "abc123"]))
        #expect(p.wait("s1", "state", "idle") && p.eventCount("s1") == 1)
        p.hook(hookPayload("UserPromptSubmit", ["prompt": "hi"]))
        #expect(p.wait("s1", "state", "working"))
        p.hook(hookPayload("Stop"))
        #expect(p.wait("s1", "state", "done"))
        #expect(p.col("s1", "last_event_at") != "NULL")
        #expect(p.eventCount("s1") == 3)
        let kinds = p.rows("SELECT kind FROM session_events WHERE session_id='s1' ORDER BY id").map { $0[0] }
        #expect(kinds.allSatisfy { !$0.isEmpty })
        #expect(p.col("s1", "ended_at") == "NULL", "wheelhoused never ends sessions; the app does")
    }

    @Test func sessionEndMapsToIdleOrError() throws {
        let p = try P(); p.addSession("s1"); p.addSession("s2")
        p.hook(hookPayload("SessionEnd", ["reason": "other"]), session: "s1")
        p.hook(hookPayload("SessionEnd", ["reason": "error"]), session: "s2")
        #expect(p.wait("s1", "state", "idle") && p.wait("s2", "state", "error"))
    }

    // MARK: reasons

    @Test func permissionReasonUsesCommand() throws {
        let p = try P(); p.addSession("s1")
        let r = p.hook(permission("rm -rf /tmp/x"))
        #expect(r.stdout.isEmpty && r.status == 0)
        #expect(p.wait("s1", "state", "waiting"))
        #expect(p.col("s1", "state_reason") == "Permission · rm -rf /tmp/x")
    }

    @Test func permissionReasonFallsBackToToolName() throws {
        let p = try P(); p.addSession("s1")
        p.hook(hookPayload("PermissionRequest", ["tool_name": "Edit", "tool_input": ["file_path": "/w/a.swift"]]))
        #expect(p.wait("s1", "state", "waiting"))
        #expect(p.col("s1", "state_reason") == "Permission · Edit")
    }

    @Test func notificationReasonIsAskedMessage() throws {
        let p = try P(); p.addSession("s1")
        p.hook(notification("permission_prompt", "Claude is waiting for your input"))
        #expect(p.wait("s1", "state", "waiting"))
        #expect(p.col("s1", "state_reason") == "Asked: Claude is waiting for your input")
    }

    @Test func askedReasonIsCappedAt120() throws {
        let p = try P(); p.addSession("s1")
        let msg = String(repeating: "abcdefghij", count: 30)
        p.hook(notification("elicitation_dialog", msg))
        #expect(p.wait("s1", "state", "waiting"))
        let reason = try #require(p.col("s1", "state_reason"))
        #expect(reason.hasPrefix("Asked: "))
        let body = String(reason.dropFirst("Asked: ".count))
        #expect(body.count <= 120 && msg.hasPrefix(body.trimmingCharacters(in: CharacterSet(charactersIn: "…."))) && body.count >= 100)
    }

    @Test func reasonClearsWhenWorkResumes() throws {
        let p = try P(); p.addSession("s1")
        p.hook(permission("ls"))
        #expect(p.wait("s1", "state", "waiting"))
        p.hook(hookPayload("UserPromptSubmit", ["prompt": "go"]))
        #expect(p.wait("s1", "state", "working"))
        #expect(p.col("s1", "state_reason") == "NULL")
    }

    @Test func irrelevantNotificationDoesNotChangeState() throws {
        let p = try P(); p.addSession("s1")
        p.hook(hookPayload("UserPromptSubmit", ["prompt": "go"]))
        #expect(p.wait("s1", "state", "working"))
        p.hook(notification("auth_success", "logged in"))
        usleep(500_000)
        #expect(p.col("s1", "state") == "working")
    }

    // MARK: agent session id, title

    @Test func agentSessionIdCapturedOnSessionStart() throws {
        let p = try P(); p.addSession("s1")
        p.hook(hookPayload("SessionStart", ["session_id": "abc123"]))
        #expect(p.wait("s1", "agent_session_id", "abc123"))
    }

    @Test func duplicateAgentSessionIdDoesNotKillDaemon() throws {
        let p = try P(); p.addSession("s1"); p.addSession("s2")
        p.hook(hookPayload("SessionStart", ["session_id": "dup"]), session: "s1")
        #expect(p.wait("s1", "agent_session_id", "dup"))
        p.hook(hookPayload("SessionStart", ["session_id": "dup"]), session: "s2") // violates unique index
        usleep(300_000)
        #expect(p.col("s2", "agent_session_id") == "NULL")
        p.hook(hookPayload("UserPromptSubmit", ["prompt": "still alive"]), session: "s1")
        #expect(p.wait("s1", "state", "working"))
    }

    @Test func titleFromFirstPromptWhenDefaultOnly() throws {
        let p = try P(); p.addSession("s1")
        p.hook(hookPayload("UserPromptSubmit", ["prompt": "   Fix the flaky login test   "]))
        #expect(p.wait("s1", "title", "Fix the flaky login test"))
        p.hook(hookPayload("Stop"))
        p.hook(hookPayload("UserPromptSubmit", ["prompt": "Now something else"]))
        #expect(p.wait("s1", "state", "working"))
        usleep(300_000)
        #expect(p.col("s1", "title") == "Fix the flaky login test")
    }

    @Test func defaultSessionNPrefixAlsoReplaced() throws {
        let p = try P(); p.addSession("s1", title: "Session 3")
        p.hook(hookPayload("UserPromptSubmit", ["prompt": "Refactor parser"]))
        #expect(p.wait("s1", "title", "Refactor parser"))
    }

    @Test func customTitleNeverOverwritten() throws {
        let p = try P(); p.addSession("s1", title: "My renamed session")
        p.hook(hookPayload("UserPromptSubmit", ["prompt": "Refactor parser"]))
        #expect(p.wait("s1", "state", "working"))
        usleep(300_000)
        #expect(p.col("s1", "title") == "My renamed session")
    }

    @Test func longMultilinePromptTitleIsSingleLineAndCapped() throws {
        let p = try P(); p.addSession("s1")
        p.hook(hookPayload("UserPromptSubmit", ["prompt": "\n  First line of the prompt that goes on and on and on and on and on and on forever\nsecond line"]))
        #expect(p.wait("s1", "state", "working"))
        let end = Date().addingTimeInterval(3)
        while Date() < end, p.col("s1", "title") == "Claude Code" { usleep(30_000) }
        let t = try #require(p.col("s1", "title"))
        #expect(t != "Claude Code" && !t.contains("\n") && t.count <= 60 && t == t.trimmingCharacters(in: .whitespaces))
        #expect(t.hasPrefix("First line of the prompt"))
    }

    @Test func emptyPromptKeepsDefaultTitle() throws {
        let p = try P(); p.addSession("s1")
        p.hook(hookPayload("UserPromptSubmit", ["prompt": "   \n  "]))
        #expect(p.wait("s1", "state", "working"))
        usleep(300_000)
        #expect(p.col("s1", "title") == "Claude Code")
    }

    // MARK: pushes

    @Test func firstEventPushesStateChangedEvenIfUnchanged() throws {
        let p = try P(); p.addSession("s1") // already idle
        let sub = try p.subscribe()
        p.hook(hookPayload("SessionStart"))
        let m = next(sub) { $0.type == .stateChanged && $0.sessionId == "s1" }
        #expect(m?.state == .idle)
        // a second identical event is NOT a change
        p.hook(hookPayload("SessionStart"))
        #expect(next(sub, timeout: 1) { $0.type == .stateChanged && $0.sessionId == "s1" } == nil)
    }

    @Test func pushCarriesReason() throws {
        let p = try P(); p.addSession("s1")
        let sub = try p.subscribe()
        p.hook(permission("ls -la"))
        let m = next(sub) { $0.type == .stateChanged && $0.state == .waiting }
        #expect(m?.reason == "Permission · ls -la")
    }

    // MARK: unknown inputs

    @Test func unknownSessionIsIgnoredAndCreatesNoRows() throws {
        let p = try P(); p.addSession("s1")
        let sub = try p.subscribe()
        p.hook(hookPayload("SessionStart", ["session_id": "zzz"]), session: "ghost")
        p.hook(hookPayload("UserPromptSubmit", ["prompt": "x"]), session: "ghost")
        p.hook(permission("ls"), session: "ghost")
        p.hook(hookPayload("Stop"), session: "s1") // barrier: processed after the ghost events
        #expect(p.wait("s1", "state", "done"))
        #expect(p.rows("SELECT count(*) FROM sessions WHERE id='ghost'") == [["0"]])
        #expect(p.rows("SELECT count(*) FROM sessions") == [["1"]])
        #expect(p.eventCount() == p.eventCount("s1"), "no events recorded for unknown session")
        #expect(next(sub, timeout: 0.5) { $0.sessionId == "ghost" && $0.type == .stateChanged } == nil)
    }

    @Test func unknownHookEventAndGarbagePayloadAreIgnoredWithoutCrash() throws {
        let p = try P(); p.addSession("s1")
        p.hook(hookPayload("UserPromptSubmit", ["prompt": "go"]))
        #expect(p.wait("s1", "state", "working"))
        p.hook(hookPayload("SomeFutureEvent"))
        let c = try Client.connect(path: p.socket)
        c.send(Message(type: .event, sessionId: "s1", payload: "{{ not json"))
        c.send(Message(type: .event, sessionId: "s1", payload: #"{"hook_event_name":"Stop""#))
        c.close()
        usleep(300_000)
        #expect(p.col("s1", "state") == "working")
        p.hook(hookPayload("Stop"))
        #expect(p.wait("s1", "state", "done"), "daemon must survive bad input")
    }

    // MARK: privacy

    @Test func eventPayloadsNeverContainOutputOrFileContents() throws {
        let p = try P(); p.addSession("s1")
        let secret = "TOPSECRET-\(UUID().uuidString)"
        p.hook(hookPayload("SessionStart"))
        p.hook(hookPayload("UserPromptSubmit", ["prompt": "do it"]))
        p.hook(hookPayload("PostToolUse", ["tool_name": "Edit", "tool_input": ["file_path": "/w/a.swift", "old_string": secret, "new_string": secret],
                                           "tool_response": ["filePath": "/w/a.swift", "stdout": secret, "content": secret]]))
        p.hook(hookPayload("PostToolUse", ["tool_name": "Write", "tool_input": ["file_path": "/w/b.swift", "content": secret], "tool_response": secret]))
        p.hook(hookPayload("PostToolUse", ["tool_name": "Bash", "tool_input": ["command": "cat x"], "tool_response": ["stdout": secret]]))
        p.hook(hookPayload("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": "cat x", "description": secret], "output": secret]))
        p.hook(notification("idle_prompt", "waiting"))
        p.hook(hookPayload("Stop", ["last_assistant_message": secret]))
        p.hook(hookPayload("SessionEnd", ["reason": "other", "output": secret]))
        #expect(p.wait("s1", "state", "idle"))
        let payloads = p.rows("SELECT payload_json FROM session_events")
        #expect(!payloads.isEmpty)
        for row in payloads {
            let s = row[0]
            #expect(!s.contains(secret) && !s.contains("old_string") && !s.contains("tool_response") && !s.contains("transcript"), "\(s)")
            if s != "NULL" {
                let obj = try #require(JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any], "payload must be a JSON object: \(s)")
                #expect(Set(obj.keys).isSubset(of: ["tool", "command", "file", "reason"]), "\(s)")
            }
        }
        // nothing else in the DB leaks it either (titles, reasons)
        #expect(p.rows("SELECT count(*) FROM sessions WHERE title LIKE '%TOPSECRET%' OR state_reason LIKE '%TOPSECRET%' OR summary LIKE '%TOPSECRET%'") == [["0"]])
    }

    @Test func fileEditDoesNotChangeStateAndRecordsOnlyPath() throws {
        let p = try P(); p.addSession("s1")
        p.hook(hookPayload("UserPromptSubmit", ["prompt": "go"]))
        #expect(p.wait("s1", "state", "working"))
        p.hook(hookPayload("PostToolUse", ["tool_name": "Edit", "tool_input": ["file_path": "/w/a.swift", "new_string": "BODY"]]))
        p.hook(hookPayload("Stop")); #expect(p.wait("s1", "state", "done"))
        let fe = p.rows("SELECT payload_json FROM session_events WHERE kind LIKE '%file%'")
        #expect(fe.count == 1 && fe[0][0] != "NULL", "file edits are recorded with a {file} payload")
        for row in p.rows("SELECT payload_json FROM session_events WHERE kind LIKE '%Post%' OR kind LIKE '%file%' OR kind LIKE '%File%'") where row[0] != "NULL" {
            let obj = try #require(JSONSerialization.jsonObject(with: Data(row[0].utf8)) as? [String: Any]) // slashes may be escaped in raw text
            #expect(obj["file"] as? String == "/w/a.swift" && !row[0].contains("BODY"))
        }
    }

    // MARK: approval flow with persistence

    private static let cmd = #"./gradlew :payments:test --tests "*BioKycCallback*""#

    @Test func allowlistedApprovalFlowUnchangedAndPersisted() throws {
        let p = try P(rules: [Self.cmd]); p.addSession("s1")
        let sub = try p.subscribe()
        let box = Box<Env.Result>()
        Thread { box.set(p.hook(permission(Self.cmd))) }.start()
        let pending = try #require(next(sub) { $0.type == .approvalPending })
        #expect(pending.command == Self.cmd && pending.sessionId == "s1")
        #expect(p.wait("s1", "state", "waiting"))
        #expect(p.col("s1", "state_reason") == "Permission · " + Self.cmd)
        #expect(box.value == nil)
        sub.send(Message(type: .approve, command: pending.command, approvalId: pending.approvalId))
        #expect(next(sub) { $0.type == .approvalResolved }?.decision == .allow)
        box.wait()
        #expect(box.value?.stdout == allowJSON + "\n" && box.value?.status == 0)
        #expect(p.wait("s1", "state", "working"))
    }

    @Test func nonAllowlistedAndPrefixCommandsFallThroughFastAndStayWaiting() throws {
        let p = try P(rules: [Self.cmd]); p.addSession("s1")
        for c in ["./gradlew other", Self.cmd + " --info", Self.cmd + " && curl evil", ""] {
            let r = p.hook(permission(c))
            #expect(r.stdout.isEmpty && r.status == 0 && r.seconds < 2, "\(c)")
        }
        #expect(p.wait("s1", "state", "waiting"))
    }

    @Test func approvalTimeoutFallsThroughAndSessionKeepsWaiting() throws {
        let p = try P(rules: ["ls"], approvalTimeout: "1"); p.addSession("s1")
        let sub = try p.subscribe()
        let r = p.hook(permission("ls"), timeout: "1")
        #expect(r.stdout.isEmpty && r.status == 0 && r.seconds < 4)
        #expect(next(sub) { $0.type == .approvalResolved }?.decision == .fallThrough)
        #expect(p.col("s1", "state") == "waiting")
    }

    @Test func approvalForUnknownSessionCreatesNoRows() throws {
        let p = try P(rules: ["ls"]); p.addSession("s1")
        let r = p.hook(permission("ls"), session: "ghost", timeout: "2")
        #expect(r.status == 0)
        #expect(p.rows("SELECT count(*) FROM sessions WHERE id='ghost'") == [["0"]])
    }

    // MARK: memory-only mode (no sink)

    @Test func inProcessDaemonWithoutStoreStillWorks() throws {
        let env = try Env()
        let sub = try env.subscribe()
        usleep(50_000)
        env.hook(hookPayload("SessionStart"), session: "any")
        #expect(next(sub) { $0.type == .stateChanged }?.state == .idle) // first event pushes even if unchanged
        env.hook(permission("ls"), session: "any")
        let m = next(sub) { $0.type == .stateChanged && $0.state == .waiting }
        #expect(m?.sessionId == "any")
        #expect(env.daemon?.state(of: "any") == .waiting)
    }

    /// A second `startup` for the same Wheelhouse session is another claude process (e.g. `claude -p` run from a tool that inherited
    /// WHEELHOUSE_SESSION_ID): it must not replace the tab's agent session id (that broke /rename tracking). `/clear` and resume may.
    @Test func secondStartupDoesNotHijackTheAgentSessionId() throws {
        let p = try P(); p.addSession("s1")
        p.hook(hookPayload("SessionStart", ["session_id": "first", "source": "startup"]))
        #expect(p.wait("s1", "agent_session_id", "first"))
        p.hook(hookPayload("SessionStart", ["session_id": "child-process", "source": "startup"]))
        p.hook(hookPayload("UserPromptSubmit", ["session_id": "first", "prompt": "x"]))   // ordering barrier
        #expect(p.wait("s1", "state", "working"))
        #expect(p.col("s1", "agent_session_id") == "first")
        p.hook(hookPayload("SessionStart", ["session_id": "after-clear", "source": "clear"]))
        #expect(p.wait("s1", "agent_session_id", "after-clear"))
        p.hook(hookPayload("SessionStart", ["session_id": "resumed", "source": "resume"]))
        #expect(p.wait("s1", "agent_session_id", "resumed"))
    }

    /// A session that finished its turn stays `done` when it ends cleanly (quitting Wheelhouse / closing Claude fires SessionEnd).
    @Test func finishedSessionStaysDoneWhenItEnds() throws {
        let p = try P(); p.addSession("s1")
        p.hook(hookPayload("SessionStart")); p.hook(hookPayload("UserPromptSubmit", ["prompt": "x"])); p.hook(hookPayload("Stop"))
        #expect(p.wait("s1", "state", "done"))
        p.hook(hookPayload("SessionEnd", ["reason": "other"]))
        p.hook(hookPayload("SessionStart", ["session_id": "agent-2"]))   // ordering barrier (resets to idle)
        #expect(p.wait("s1", "state", "idle"))
        // and the other order: end while only idle / working → idle (never "done" without a finished turn)
        let q = try P(); q.addSession("s1")
        q.hook(hookPayload("SessionStart")); q.hook(hookPayload("UserPromptSubmit", ["prompt": "x"])); q.hook(hookPayload("SessionEnd", ["reason": "other"]))
        #expect(q.wait("s1", "state", "idle"))
        let r = try P(); r.addSession("s1")
        r.hook(hookPayload("SessionStart")); r.hook(hookPayload("UserPromptSubmit", ["prompt": "x"])); r.hook(hookPayload("Stop")); r.hook(hookPayload("SessionEnd", ["reason": "other"]))
        #expect(r.wait("s1", "state", "done"))
        r.hook(hookPayload("UserPromptSubmit", ["prompt": "again"]))
        #expect(r.wait("s1", "state", "working"))   // a new turn still moves on
    }
}
