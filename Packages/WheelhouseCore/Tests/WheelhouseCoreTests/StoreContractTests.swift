import Foundation
import SQLite3
import Testing
@testable import WheelhouseCore

// Acceptance tests for the WheelhouseStore contract (docs/contracts/m2.md, schema-v1.sql).
// Throwaway DB files only; raw SQLite3 is used to inspect/poke the file independently of the store.

private let now = 1_000_000

private final class TempDB {
    let dir: URL
    var path: String { dir.appendingPathComponent("wheelhouse.sqlite").path }
    init() { dir = FileManager.default.temporaryDirectory.appendingPathComponent("wheelhouse-store-\(UUID().uuidString)"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: dir) }
    func store() throws -> WheelhouseStore { try WheelhouseStore(path: path) }

    /// Raw query returning first column as strings. Throws on SQL error (message in description).
    @discardableResult func raw(_ sql: String) throws -> [String] {
        var db: OpaquePointer?
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw RawError.msg("open") }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 5000)
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw RawError.msg(String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(stmt) }
        var out: [String] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW { out.append(sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? "NULL") }
            else if rc == SQLITE_DONE { break }
            else { throw RawError.msg(String(cString: sqlite3_errmsg(db))) }
        }
        return out
    }
}
private enum RawError: Error { case msg(String) }

private func repo(_ id: String, _ name: String? = nil, path: String? = nil) -> Repo { Repo(id: id, name: name ?? id, path: path ?? "/code/\(id)", createdAt: now - 1000) }
private func proj(_ id: String, _ repo: String, active: Int, status: ProjectStatus = .live) -> Project {
    Project(id: id, repoId: repo, name: "P-\(id)", status: status, createdAt: now - 500, lastActiveAt: active)
}
private func sess(_ id: String, _ project: String, _ state: SessionState = .idle, reason: String? = nil, agent: AgentID = .claude,
                  agentSessionId: String? = nil, started: Int = now - 400, ended: Int? = nil, lastEvent: Int? = nil) -> Session {
    Session(id: id, projectId: project, agent: agent, title: "S-\(id)", agentSessionId: agentSessionId, cwd: "/tmp", state: state,
            stateReason: reason, startedAt: started, endedAt: ended, lastEventAt: lastEvent)
}

/// Poll until `cond` holds or timeout.
private func eventually(_ seconds: Double = 5, _ cond: @Sendable () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if cond() { return true }; try? await Task.sleep(nanoseconds: 20_000_000) }
    return cond()
}
private final class Box<T: Sendable>: @unchecked Sendable {
    private let l = NSLock(); private var v: T
    init(_ v: T) { self.v = v }
    var value: T { get { l.lock(); defer { l.unlock() }; return v } set { l.lock(); v = newValue; l.unlock() } }
}

@Suite("WheelhouseStore contract")
struct StoreContractTests {

    // MARK: migration / pragmas

    @Test func migrationCreatesAllTablesAndIndexes() throws {
        let t = TempDB(); _ = try t.store()
        let tables = Set(try t.raw("SELECT name FROM sqlite_master WHERE type='table'"))
        for n in ["repos", "projects", "sessions", "session_events", "todos", "approval_rules", "pending_approvals"] {
            #expect(tables.contains(n), "missing table \(n)")
        }
        let idx = Set(try t.raw("SELECT name FROM sqlite_master WHERE type='index'"))
        for n in ["idx_projects_repo", "idx_sessions_project", "idx_sessions_parent", "idx_sessions_agent_id", "idx_events_session",
                  "idx_todos_repo", "idx_todos_project", "idx_rules_unique", "idx_approvals_session"] {
            #expect(idx.contains(n), "missing index \(n)")
        }
    }

    @Test func fileDBUsesWAL() throws {
        let t = TempDB(); _ = try t.store()
        #expect(try t.raw("PRAGMA journal_mode") == ["wal"])
    }

    @Test func inMemoryStoreWorks() throws {
        let s = try WheelhouseStore(path: nil)
        try s.insert(repo("r")); try s.insert(proj("p", "r", active: now))
        #expect(try s.sidebarSnapshot(now: now).liveCount == 1)
        try s.loadSampleData(now: now)
        #expect(try s.sidebarSnapshot(now: now).groups.count == 4)
    }

    @Test func reopeningFileDBKeepsDataAndReMigratesCleanly() throws {
        let t = TempDB()
        do {
            let s = try t.store()
            try s.insert(repo("r")); try s.insert(proj("p", "r", active: now)); try s.insert(sess("s", "p", .waiting, reason: "why"))
        }
        let s2 = try t.store()   // second open must not fail on already-applied v1
        let snap = try s2.sidebarSnapshot(now: now)
        #expect(snap.liveCount == 1)
        #expect(snap.needsYou.map(\.id) == ["s"])
        #expect(try t.raw("PRAGMA journal_mode") == ["wal"])
    }

    // MARK: constraints

    @Test func orphanInsertsThrow() throws {
        let s = try WheelhouseStore(path: nil)
        #expect(throws: (any Error).self) { try s.insert(proj("p", "nope", active: now)) }
        try s.insert(repo("r")); try s.insert(proj("p", "r", active: now))
        #expect(throws: (any Error).self) { try s.insert(sess("s", "missing-project")) }
        #expect(throws: (any Error).self) { try s.insert(Session(id: "c", projectId: "p", title: "t", cwd: "/", parentSessionId: "ghost", startedAt: now)) }
        #expect(throws: (any Error).self) { try s.insert(Todo(id: "t", repoId: "missing", text: "x", createdAt: now)) }
        #expect(throws: (any Error).self) { try s.insert(Todo(id: "t2", projectId: "missing", text: "x", createdAt: now)) }
        // Valid todo with neither repo nor project is allowed by the schema (both nullable).
        try s.insert(Todo(id: "t3", text: "loose", createdAt: now))
    }

    @Test func foreignKeysPragmaOnForFileStore() throws {
        // The raw connection has its own pragma state, so verify through behaviour on a file store.
        let t = TempDB(); let s = try t.store()
        #expect(throws: (any Error).self) { try s.insert(proj("p", "nope", active: now)) }
        #expect(try t.raw("SELECT count(*) FROM projects") == ["0"])
    }

    @Test func checkConstraintsRejectBadValues() throws {
        let t = TempDB(); let s = try t.store()
        try s.insert(repo("r")); try s.insert(proj("p", "r", active: now)); try s.insert(sess("s", "p"))
        func bad(_ sql: String) { #expect(throws: (any Error).self) { try t.raw(sql) } }
        bad("INSERT INTO projects(id,repo_id,name,status,created_at,last_active_at) VALUES('x','r','n','bogus',1,1)")
        bad("INSERT INTO sessions(id,project_id,agent,title,cwd,state,started_at) VALUES('x','p','gpt','t','/','idle',1)")
        bad("INSERT INTO sessions(id,project_id,agent,title,cwd,state,started_at) VALUES('x','p','claude','t','/','sleeping',1)")
        bad("UPDATE sessions SET state='nope' WHERE id='s'")
        bad("INSERT INTO approval_rules(id,tool,pattern_kind,pattern,created_at) VALUES('a','Bash','regex','x',1)")
        bad("INSERT INTO pending_approvals(id,session_id,tool,created_at,decision) VALUES('a','s','Bash',1,'maybe')")
        // good controls so the failures above are attributable to CHECK, not typos
        #expect(throws: Never.self) { try t.raw("INSERT INTO approval_rules(id,tool,pattern_kind,pattern,created_at) VALUES('a','Bash','exact','ls',1)") }
        #expect(throws: Never.self) { try t.raw("INSERT INTO pending_approvals(id,session_id,tool,created_at,decision) VALUES('a','s','Bash',1,'allow')") }
        // approval rule uniqueness (tool, kind, pattern)
        bad("INSERT INTO approval_rules(id,tool,pattern_kind,pattern,created_at) VALUES('b','Bash','exact','ls',2)")
        #expect(throws: Never.self) { try t.raw("INSERT INTO approval_rules(id,tool,pattern_kind,pattern,created_at) VALUES('c','Bash','glob','ls',2)") }
    }

    @Test func projectStatusDefaultsLiveAtSQLLevel() throws {
        let t = TempDB(); let s = try t.store()
        try s.insert(repo("r"))
        try t.raw("INSERT INTO projects(id,repo_id,name,created_at,last_active_at) VALUES('p','r','n',1,1)")
        #expect(try t.raw("SELECT status FROM projects WHERE id='p'") == ["live"])
        _ = s
    }

    @Test func repoPathIsUnique() throws {
        let s = try WheelhouseStore(path: nil)
        try s.insert(repo("a", path: "/same"))
        #expect(throws: (any Error).self) { try s.insert(repo("b", path: "/same")) }
        #expect(throws: (any Error).self) { try s.insert(repo("a", path: "/other")) }  // dup primary key
        try s.insert(repo("c", path: "/different"))
    }

    @Test func agentSessionIdUniqueWhenNonNullPerAgent() throws {
        let s = try WheelhouseStore(path: nil)
        try s.insert(repo("r")); try s.insert(proj("p", "r", active: now))
        try s.insert(sess("s1", "p", agent: .claude, agentSessionId: "abc"))
        #expect(throws: (any Error).self) { try s.insert(sess("s2", "p", agent: .claude, agentSessionId: "abc")) }
        try s.insert(sess("s3", "p", agent: .codex, agentSessionId: "abc"))      // same id, other agent
        try s.insert(sess("n1", "p", agent: .claude, agentSessionId: nil))        // NULLs never collide
        try s.insert(sess("n2", "p", agent: .claude, agentSessionId: nil))
        try s.insert(sess("n3", "p", agent: .claude, agentSessionId: nil))
    }

    // MARK: snapshot rules

    @Test func emptyStoreSnapshotIsEmpty() throws {
        let snap = try WheelhouseStore(path: nil).sidebarSnapshot(now: now)
        #expect(snap.groups.isEmpty && snap.needsYou.isEmpty && snap.todos.isEmpty && snap.watcherCount == 0 && snap.liveCount == 0)
    }

    @Test func groupAndRowOrdering() throws {
        let s = try WheelhouseStore(path: nil)
        try s.insert(repo("a")); try s.insert(repo("b")); try s.insert(repo("c")); try s.insert(repo("onlyArchived"))
        try s.insert(proj("a1", "a", active: 100)); try s.insert(proj("a2", "a", active: 300))
        try s.insert(proj("b1", "b", active: 200)); try s.insert(proj("b2", "b", active: 250))
        try s.insert(proj("c1", "c", active: 50))
        try s.insert(proj("z", "onlyArchived", active: 9_999, status: .archived))
        // an archived project with the newest timestamp must NOT lift its repo's group order
        try s.insert(proj("c-arch", "c", active: 10_000, status: .archived))
        let snap = try s.sidebarSnapshot(now: now)
        // M4 contract section 3 change 1: live-less repos with archived projects keep a group, after the live groups
        #expect(snap.groups.map(\.repo.id) == ["a", "b", "c", "onlyArchived"])           // a(300) > b(250) > c(50)
        #expect(snap.groups[0].live.map(\.id) == ["a2", "a1"])
        #expect(snap.groups[1].live.map(\.id) == ["b2", "b1"])
        #expect(snap.groups[2].archivedCount == 1)
        #expect(snap.groups[0].archivedCount == 0)
        #expect(snap.groups[3].live.isEmpty && snap.groups[3].archivedCount == 1)
        #expect(snap.liveCount == 5)
    }

    @Test func rowStatePriorityAndNeedsCount() throws {
        let s = try WheelhouseStore(path: nil)
        try s.insert(repo("r"))
        for p in ["none", "idleDone", "work", "err", "wait", "ended"] { try s.insert(proj(p, "r", active: now)) }
        try s.insert(sess("i1", "idleDone", .idle)); try s.insert(sess("d1", "idleDone", .done))
        try s.insert(sess("w1", "work", .working)); try s.insert(sess("w2", "work", .done))
        try s.insert(sess("e1", "err", .error)); try s.insert(sess("e2", "err", .working)); try s.insert(sess("e3", "err", .done))
        try s.insert(sess("q1", "wait", .waiting)); try s.insert(sess("q2", "wait", .error)); try s.insert(sess("q3", "wait", .waiting)); try s.insert(sess("q4", "wait", .working))
        // ended sessions are ignored for state and needs, even when waiting/error
        try s.insert(sess("x1", "ended", .waiting, ended: now - 10)); try s.insert(sess("x2", "ended", .error, ended: now - 10))
        try s.insert(sess("x3", "wait", .waiting, ended: now - 10))
        let rows = Dictionary(uniqueKeysWithValues: try s.sidebarSnapshot(now: now).groups.flatMap(\.live).map { ($0.id, $0) })
        #expect(rows["none"]?.state == .idle && rows["none"]?.needsCount == 0)
        #expect(rows["idleDone"]?.state == .done)
        #expect(rows["work"]?.state == .working)
        #expect(rows["err"]?.state == .error && rows["err"]?.needsCount == 0)
        #expect(rows["wait"]?.state == .waiting)
        #expect(rows["wait"]?.needsCount == 2)           // q1,q3 only; x3 ended
        #expect(rows["ended"]?.state == .idle && rows["ended"]?.needsCount == 0)
    }

    @Test func needsYouOrderSinceAndReason() throws {
        let s = try WheelhouseStore(path: nil)
        try s.insert(repo("r")); try s.insert(proj("p1", "r", active: now)); try s.insert(proj("p2", "r", active: now))
        try s.insert(sess("old", "p1", .waiting, reason: "Permission · ls", started: 100, lastEvent: 500))
        try s.insert(sess("new", "p2", .waiting, reason: "Asked: ok?", started: 100, lastEvent: 900))
        try s.insert(sess("noEvent", "p1", .waiting, reason: nil, started: 700, lastEvent: nil))   // since = started_at, reason ""
        try s.insert(sess("working", "p1", .working, started: 950, lastEvent: 950))
        try s.insert(sess("endedWait", "p1", .waiting, reason: "gone", started: 100, ended: 800, lastEvent: 990))
        let items = try s.sidebarSnapshot(now: now).needsYou
        #expect(items.map(\.id) == ["new", "noEvent", "old"])
        #expect(items.map(\.since) == [900, 700, 500])
        #expect(items.map(\.reason) == ["Asked: ok?", "", "Permission · ls"])
        #expect(items[0].projectId == "p2" && items[0].projectName == "P-p2")
        #expect(items[1].projectId == "p1")
    }

    @Test func todosExcludeDoneNewestFirstWithRepoNames() throws {
        let s = try WheelhouseStore(path: nil)
        try s.insert(repo("r", "myrepo")); try s.insert(proj("p", "r", active: now))
        try s.insert(Todo(id: "t1", repoId: "r", text: "a", createdAt: 100))
        try s.insert(Todo(id: "t2", repoId: "r", text: "b", createdAt: 300))
        try s.insert(Todo(id: "t3", projectId: "p", text: "c", createdAt: 200))
        try s.insert(Todo(id: "done", repoId: "r", text: "d", createdAt: 400, doneAt: 450))
        let snap = try s.sidebarSnapshot(now: now)
        #expect(snap.todos.map(\.id) == ["t2", "t3", "t1"])
        #expect(snap.todoRepoNames["r"] == "myrepo")
        #expect(snap.watcherCount == 0)
    }

    @Test func shortLabelIsFirstThreeLetters() throws {
        let s = try WheelhouseStore(path: nil)
        try s.insert(repo("r1", "payments-service")); try s.insert(repo("r2", "ab"))
        try s.insert(proj("p1", "r1", active: 2)); try s.insert(proj("p2", "r2", active: 1))
        let labels = Dictionary(uniqueKeysWithValues: try s.sidebarSnapshot(now: now).groups.map { ($0.repo.id, $0.shortLabel) })
        #expect(labels["r1"] == "pay")
        #expect(labels["r2"] == "ab")
    }

    // MARK: mutations

    @Test func setSessionStateBumpsLastEventAndProjectActivity() throws {
        let s = try WheelhouseStore(path: nil)
        try s.insert(repo("r")); try s.insert(proj("p", "r", active: 100)); try s.insert(proj("other", "r", active: 150))
        try s.insert(sess("s", "p", .idle, started: 50, lastEvent: 60))
        try s.setSessionState(id: "s", state: .waiting, reason: "Permission · rm", at: 777)
        var snap = try s.sidebarSnapshot(now: now)
        #expect(snap.needsYou.first?.since == 777)            // last_event_at bumped
        #expect(snap.needsYou.first?.reason == "Permission · rm")
        let rows = snap.groups.flatMap(\.live)
        #expect(rows.first { $0.id == "p" }?.project.lastActiveAt == 777)
        #expect(rows.first { $0.id == "other" }?.project.lastActiveAt == 150)   // untouched
        #expect(rows.map(\.id) == ["p", "other"])              // re-ordered by new activity
        // transition away clears it from needsYou and reason may be nil
        try s.setSessionState(id: "s", state: .working, reason: nil, at: 800)
        snap = try s.sidebarSnapshot(now: now)
        #expect(snap.needsYou.isEmpty)
        #expect(snap.groups.flatMap(\.live).first { $0.id == "p" }?.state == .working)
        #expect(snap.groups.flatMap(\.live).first { $0.id == "p" }?.project.lastActiveAt == 800)
    }

    @Test func setProjectStatusMovesInAndOutOfLive() throws {
        let s = try WheelhouseStore(path: nil)
        try s.insert(repo("r")); try s.insert(proj("p1", "r", active: 100)); try s.insert(proj("p2", "r", active: 200))
        try s.setProjectStatus(id: "p2", .archived)
        var g = try s.sidebarSnapshot(now: now).groups
        #expect(g.count == 1 && g[0].live.map(\.id) == ["p1"] && g[0].archivedCount == 1)
        try s.setProjectStatus(id: "p1", .archived)
        g = try s.sidebarSnapshot(now: now).groups
        #expect(g.count == 1 && g[0].live.isEmpty && g[0].archivedCount == 2)   // M4: archived-only repo keeps its group
        try s.setProjectStatus(id: "p2", .live)
        g = try s.sidebarSnapshot(now: now).groups
        #expect(g.count == 1 && g[0].live.map(\.id) == ["p2"] && g[0].archivedCount == 1)
    }

    // MARK: sample data

    @Test func sampleDataMatchesCanvasSnapshotAndIsIdempotent() throws {
        let s = try WheelhouseStore(path: nil)
        try s.loadSampleData(now: now)
        #expect(try s.sidebarSnapshot(now: now) == SidebarSnapshot.sample(now: now).zeroingWatchers())
        try s.loadSampleData(now: now)                          // second call: no throw, no duplicates
        #expect(try s.sidebarSnapshot(now: now) == SidebarSnapshot.sample(now: now).zeroingWatchers())
    }

    @Test func sampleDataIsDeterministicForAnotherNow() throws {
        let s = try WheelhouseStore(path: nil)
        try s.loadSampleData(now: 1_700_000_000)
        #expect(try s.sidebarSnapshot(now: 1_700_000_000) == SidebarSnapshot.sample(now: 1_700_000_000).zeroingWatchers())
    }

    @Test func sampleDataWipesNothingElse() throws {
        let t = TempDB(); let s = try t.store()
        try s.insert(repo("mine", path: "/mine")); try s.insert(proj("mine-arch", "mine", active: 5, status: .archived))
        try s.loadSampleData(now: now)
        #expect(try t.raw("SELECT count(*) FROM repos WHERE id='mine'") == ["1"])
        #expect(try t.raw("SELECT count(*) FROM projects WHERE id='mine-arch'") == ["1"])
        #expect(try t.raw("SELECT count(*) FROM repos") == ["4"])
    }

    // MARK: observation

    @Test func observeSidebarFiresInitiallyAndAfterWrite() async throws {
        let t = TempDB(); let s = try t.store()
        try s.insert(repo("r"))
        let latest = Box<SidebarSnapshot?>(nil)
        let token = s.observeSidebar(now: { now }) { latest.value = $0 }
        try s.insert(proj("p", "r", active: now))
        #expect(await eventually { latest.value?.liveCount == 1 })
        try s.insert(sess("s", "p", .waiting, reason: "hi", lastEvent: now))
        #expect(await eventually { latest.value?.needsYou.map(\.id) == ["s"] })
        try s.setSessionState(id: "s", state: .done, reason: nil, at: now + 1)
        #expect(await eventually { latest.value?.needsYou.isEmpty == true })
        withExtendedLifetime(token) {}
    }

    @Test func observeSidebarStopsWhenTokenReleased() async throws {
        let s = try WheelhouseStore(path: nil)
        try s.insert(repo("r"))
        let calls = Box(0)
        var token: AnyObject? = s.observeSidebar(now: { now }) { _ in calls.value += 1 }
        _ = await eventually(1) { calls.value > 0 }
        token = nil
        try await Task.sleep(nanoseconds: 100_000_000)
        let before = calls.value
        try s.insert(proj("p", "r", active: now))
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(calls.value == before)
        _ = token
    }

    @Test func defaultPathIsUnderApplicationSupportWheelhouse() {
        let p = WheelhouseStore.defaultPath()
        #expect(p.hasSuffix("Library/Application Support/Wheelhouse/wheelhouse.sqlite"))
    }
}
