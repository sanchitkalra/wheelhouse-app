import Foundation
import SQLite3
import Testing
@testable import WheelhouseCore

// Acceptance tests for docs/contracts/m3.md "WheelhouseCore additions". Throwaway DB files only.

private let t0 = 1_000_000

private final class TempDB {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wheelhouse-sess-\(UUID().uuidString)")
    var path: String { dir.appendingPathComponent("wheelhouse.sqlite").path }
    init() { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    /// Kept alive for the whole test process (stores outlive their TempDB handle); swept by the OS temp cleaner.
    nonisolated(unsafe) static var keep: [TempDB] = []
    static let lock = NSLock()
    deinit { try? FileManager.default.removeItem(at: dir) }
    /// Rows of raw query as arrays of strings ("NULL" for null).
    func rows(_ sql: String) -> [[String]] {
        var db: OpaquePointer?
        guard sqlite3_open(path, &db) == SQLITE_OK else { return [] }
        defer { sqlite3_close(db) }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return [["ERR " + String(cString: sqlite3_errmsg(db))]] }
        defer { sqlite3_finalize(st) }
        var out: [[String]] = []
        while sqlite3_step(st) == SQLITE_ROW {
            out.append((0..<sqlite3_column_count(st)).map { sqlite3_column_text(st, $0).map { String(cString: $0) } ?? "NULL" })
        }
        return out
    }
}

private func fixture(_ t: TempDB) throws -> WheelhouseStore {
    TempDB.lock.lock(); TempDB.keep.append(t); TempDB.lock.unlock()
    let s = try WheelhouseStore(path: t.path)
    try s.insert(Repo(id: "r1", name: "repo", path: "/code/repo", createdAt: t0))
    try s.insert(Project(id: "p1", repoId: "r1", name: "P1", branch: "main", createdAt: t0, lastActiveAt: t0))
    try s.insert(Project(id: "p2", repoId: "r1", name: "P2", createdAt: t0, lastActiveAt: t0))
    return s
}
private func sess(_ id: String, _ project: String = "p1", started: Int = t0, agent: AgentID = .claude, title: String = "Claude Code",
                  state: SessionState = .idle, reason: String? = nil, ended: Int? = nil, agentSessionId: String? = nil) -> Session {
    Session(id: id, projectId: project, agent: agent, title: title, agentSessionId: agentSessionId, cwd: "/tmp", state: state,
            stateReason: reason, startedAt: started, endedAt: ended)
}

@Suite struct SessionStoreContractTests {

    // MARK: lookups

    @Test func sessionByIdAndMissing() throws {
        let s = try fixture(TempDB())
        try s.insert(sess("a", started: t0 + 5))
        let got = try #require(try s.session(id: "a"))
        #expect(got.id == "a" && got.projectId == "p1" && got.startedAt == t0 + 5 && got.endedAt == nil && got.state == .idle)
        #expect(try s.session(id: "nope") == nil)
    }

    @Test func projectAndRepoLookup() throws {
        let s = try fixture(TempDB())
        #expect(try s.project(id: "p1")?.branch == "main")
        #expect(try s.project(id: "p1")?.repoId == "r1")
        #expect(try s.project(id: "nope") == nil)
        #expect(try s.repo(id: "r1")?.path == "/code/repo")
        #expect(try s.repo(id: "nope") == nil)
    }

    // MARK: openSessions

    @Test func openSessionsFiltersByProjectAndEndedAndOrdersByStart() throws {
        let s = try fixture(TempDB())
        try s.insert(sess("late", started: t0 + 30))
        try s.insert(sess("early", started: t0 + 10))
        try s.insert(sess("mid", started: t0 + 20))
        try s.insert(sess("ended", started: t0 + 5, ended: t0 + 6))
        try s.insert(sess("other", "p2", started: t0 + 1))
        #expect(try s.openSessions(projectId: "p1").map(\.id) == ["early", "mid", "late"])
        #expect(try s.openSessions(projectId: "p2").map(\.id) == ["other"])
        #expect(try s.openSessions(projectId: "nope").isEmpty)
    }

    // MARK: endSession / reopenSession

    @Test func endSessionSetsEndedAtAndState() throws {
        let s = try fixture(TempDB())
        try s.insert(sess("a", state: .working))
        try s.insert(sess("b", state: .working))
        try s.endSession(id: "a", state: .idle, at: t0 + 50)
        try s.endSession(id: "b", state: .error, at: t0 + 60)
        let a = try #require(try s.session(id: "a")), b = try #require(try s.session(id: "b"))
        #expect(a.endedAt == t0 + 50 && a.state == .idle)
        #expect(b.endedAt == t0 + 60 && b.state == .error)
        #expect(try s.openSessions(projectId: "p1").isEmpty)
    }

    @Test func endSessionOnlyTouchesThatSession() throws {
        let s = try fixture(TempDB())
        try s.insert(sess("a")); try s.insert(sess("b", state: .working))
        try s.endSession(id: "a", state: .idle, at: t0 + 1)
        let b = try #require(try s.session(id: "b"))
        #expect(b.endedAt == nil && b.state == .working)
    }

    @Test func reopenClearsEndedAtAndSetsIdle() throws {
        let s = try fixture(TempDB())
        try s.insert(sess("a", started: t0, agentSessionId: "ag-1"))
        try s.endSession(id: "a", state: .error, at: t0 + 10)
        try s.reopenSession(id: "a", at: t0 + 20)
        let a = try #require(try s.session(id: "a"))
        #expect(a.endedAt == nil && a.state == .idle)
        #expect(a.agentSessionId == "ag-1", "resume needs the agent session id kept")
        #expect(a.startedAt == t0)
        #expect(try s.openSessions(projectId: "p1").map(\.id) == ["a"])
    }

    // MARK: markAllOpenSessionsDetached

    @Test func detachedResetsOpenSessionsAcrossProjectsAndLeavesEndedAlone() throws {
        let s = try fixture(TempDB())
        try s.insert(sess("w", state: .working, reason: "x"))
        try s.insert(sess("q", "p2", state: .waiting, reason: "Permission · ls"))
        try s.insert(sess("dead", state: .error, reason: "boom", ended: t0 + 9))
        try s.markAllOpenSessionsDetached(at: t0 + 100)
        for id in ["w", "q"] {
            let x = try #require(try s.session(id: id))
            #expect(x.state == .idle && x.stateReason == nil && x.endedAt == nil, "\(id)")
        }
        let d = try #require(try s.session(id: "dead"))
        #expect(d.state == .error && d.stateReason == "boom" && d.endedAt == t0 + 9)
    }

    @Test func detachedWithNoSessionsIsNoOp() throws {
        try fixture(TempDB()).markAllOpenSessionsDetached(at: t0)
    }

    // MARK: agent session id

    @Test func setAgentSessionIdPersistsAndIsIdempotent() throws {
        let s = try fixture(TempDB())
        try s.insert(sess("a"))
        try s.setAgentSessionId(id: "a", "ag-1")
        #expect(try s.session(id: "a")?.agentSessionId == "ag-1")
        try s.setAgentSessionId(id: "a", "ag-1") // resumed claude re-emits SessionStart with same id
        #expect(try s.session(id: "a")?.agentSessionId == "ag-1")
    }

    @Test func setAgentSessionIdDuplicateForSameAgentThrowsAndKeepsOriginal() throws {
        let s = try fixture(TempDB())
        try s.insert(sess("a")); try s.insert(sess("b"))
        try s.setAgentSessionId(id: "a", "ag-1")
        #expect(throws: (any Error).self) { try s.setAgentSessionId(id: "b", "ag-1") }
        #expect(try s.session(id: "a")?.agentSessionId == "ag-1")
        #expect(try s.session(id: "b")?.agentSessionId == nil)
    }

    @Test func setAgentSessionIdSameValueAllowedForDifferentAgent() throws {
        let s = try fixture(TempDB())
        try s.insert(sess("a", agent: .claude)); try s.insert(sess("b", agent: .codex))
        try s.setAgentSessionId(id: "a", "ag-1")
        try s.setAgentSessionId(id: "b", "ag-1")
        #expect(try s.session(id: "b")?.agentSessionId == "ag-1")
    }

    // MARK: title

    @Test func setSessionTitle() throws {
        let s = try fixture(TempDB())
        try s.insert(sess("a")); try s.insert(sess("b"))
        try s.setSessionTitle(id: "a", "Fix the login bug")
        #expect(try s.session(id: "a")?.title == "Fix the login bug")
        #expect(try s.session(id: "b")?.title == "Claude Code")
    }

    @Test func titleSurvivesQuotesAndUnicode() throws {
        let s = try fixture(TempDB())
        try s.insert(sess("a"))
        let title = "it's \"quoted\"; DROP TABLE sessions; -- é✓"
        try s.setSessionTitle(id: "a", title)
        #expect(try s.session(id: "a")?.title == title)
    }

    // MARK: recordEvent

    @Test func recordEventInsertsRowsInOrder() throws {
        let t = TempDB(); let s = try fixture(t)
        try s.insert(sess("a"))
        try s.recordEvent(sessionId: "a", kind: "UserPromptSubmit", payloadJSON: nil, at: t0 + 1)
        try s.recordEvent(sessionId: "a", kind: "PermissionRequest", payloadJSON: #"{"tool":"Bash","command":"ls"}"#, at: t0 + 2)
        try s.recordEvent(sessionId: "a", kind: "Stop", payloadJSON: nil, at: t0 + 2)
        let r = t.rows("SELECT session_id, ts, kind, payload_json FROM session_events ORDER BY id")
        #expect(r == [["a", "\(t0 + 1)", "UserPromptSubmit", "NULL"],
                      ["a", "\(t0 + 2)", "PermissionRequest", #"{"tool":"Bash","command":"ls"}"#],
                      ["a", "\(t0 + 2)", "Stop", "NULL"]])
    }

    @Test func recordEventForUnknownSessionThrowsAndWritesNothing() throws {
        let t = TempDB(); let s = try fixture(t)
        #expect(throws: (any Error).self) { try s.recordEvent(sessionId: "ghost", kind: "Stop", payloadJSON: nil, at: t0) }
        #expect(t.rows("SELECT count(*) FROM session_events") == [["0"]])
    }

    @Test func eventsAreScopedPerSession() throws {
        let t = TempDB(); let s = try fixture(t)
        try s.insert(sess("a")); try s.insert(sess("b"))
        try s.recordEvent(sessionId: "a", kind: "Stop", payloadJSON: nil, at: t0)
        #expect(t.rows("SELECT count(*) FROM session_events WHERE session_id='b'") == [["0"]])
    }

    // MARK: persistence across reopen

    @Test func changesSurviveReopeningTheFile() throws {
        let t = TempDB()
        do {
            let s = try fixture(t)
            try s.insert(sess("a")); try s.setSessionTitle(id: "a", "kept"); try s.endSession(id: "a", state: .error, at: t0 + 3)
        }
        let s2 = try WheelhouseStore(path: t.path)
        let a = try #require(try s2.session(id: "a"))
        #expect(a.title == "kept" && a.state == .error && a.endedAt == t0 + 3)
    }
}
