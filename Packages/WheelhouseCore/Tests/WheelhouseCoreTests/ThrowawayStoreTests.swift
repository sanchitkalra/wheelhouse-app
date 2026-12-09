import Foundation
import Testing
import GRDB
@testable import WheelhouseCore

// docs/contracts/mt.md sections 0-1, 8: identity (T1), ensure (T2), schema untouched (T10). Written from the contract only.

func twStore() throws -> WheelhouseStore {
    let s = try memStore()
    try addRepoRow(s, "r1", "pay", path: "/code/pay")
    try addRepoRow(s, "r2", "web", path: "/code/web")
    return s
}
func twDump(_ s: WheelhouseStore, _ table: String) throws -> [String] {
    try s.db.read { try Row.fetchAll($0, sql: "SELECT * FROM \(table) ORDER BY rowid").map { String(describing: $0) } }
}
func twTables(_ s: WheelhouseStore) throws -> [String] {
    try s.db.read { try String.fetchAll($0, sql: "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name") }
}
func twChanges(_ s: WheelhouseStore) throws -> Int { try s.db.read { try Int.fetchOne($0, sql: "SELECT total_changes()") ?? -1 } }

@Suite struct ThrowawayStoreTests {
    @Test func idIsDerivedFromRepoOnly() {
        #expect(Throwaway.idPrefix == "throwaway:" && Throwaway.displayName == "Throwaway")
        #expect(Throwaway.projectID(forRepo: "r1") == "throwaway:r1")
        #expect(Throwaway.isThrowaway(projectID: "throwaway:r1"))
        #expect(Throwaway.repoID(ofThrowaway: "throwaway:r1") == "r1")
        for id in ["p1", UUID().uuidString, "p-kyc", "Throwaway", "throwaway", "x-throwaway:r1", " throwaway:r1"] {
            #expect(!Throwaway.isThrowaway(projectID: id), "\(id)")
            #expect(Throwaway.repoID(ofThrowaway: id) == nil)
        }
        // name, path and branch never decide
        let real = Project(id: "p9", repoId: "r1", name: "Throwaway", branch: nil, worktreePath: "/code/pay", createdAt: T0, lastActiveAt: T0)
        #expect(!real.isThrowaway)
        let odd = Project(id: "throwaway:r1", repoId: "r1", name: "Whatever", branch: "feat", worktreePath: "/elsewhere", createdAt: T0, lastActiveAt: T0)
        #expect(odd.isThrowaway)
    }

    @Test func userProjectNamedThrowawayIsOrdinary() throws {
        let s = try twStore()
        let p = try s.createProject(repoId: "r1", name: "Throwaway", branch: "throwaway", worktreePath: "/code/pay-throwaway", id: "u1", now: T0)
        #expect(!p.isThrowaway)
        try s.renameProject(id: "u1", name: "Renamed")
        let snap = try s.sidebarSnapshot(now: T0 + 10)
        #expect(snap.groups.first?.projectCount == 1 && snap.liveCount == 1 && snap.firstSelectableProjectID == "u1")
        try s.archiveProject(id: "u1", now: T0 + 20)
        #expect(try s.project(id: "u1")?.status == .archived)
    }

    @Test func ensureCreatesRowOnce() throws {
        let s = try twStore()
        let p = try s.ensureThrowaway(repoId: "r1", now: T0 + 5)
        #expect(p.id == "throwaway:r1" && p.repoId == "r1" && p.name == "Throwaway")
        #expect(p.branch == nil && p.worktreePath == "/code/pay" && p.planPath == nil)
        #expect(p.status == .live && p.createdAt == T0 + 5 && p.lastActiveAt == T0 + 5)
        #expect(try s.project(id: "throwaway:r1") == p)
        #expect(try s.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM projects") } == 1)
    }

    @Test func ensureIsIdempotentNoWrite() throws {
        let s = try twStore()
        let first = try s.ensureThrowaway(repoId: "r1", now: T0)
        let changes = try twChanges(s)
        let again = try s.ensureThrowaway(repoId: "r1", now: T0 + 999)
        #expect(again == first, "a correct row is returned unchanged (no timestamp bump)")
        #expect(try twChanges(s) == changes, "no write, so no spurious observation tick")
        #expect(try s.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM projects") } == 1)
    }

    @Test func ensureRepairsNameStatusPathBranch() throws {
        let s = try twStore()
        try s.insert(Project(id: "throwaway:r1", repoId: "r1", name: "Oops", branch: "feat/x", worktreePath: "/old/path", planPath: "plan.md",
                             status: .archived, createdAt: T0, lastActiveAt: T0 + 7))
        let p = try s.ensureThrowaway(repoId: "r1", now: T0 + 100)
        #expect(p.name == "Throwaway" && p.branch == nil && p.worktreePath == "/code/pay" && p.status == .live)
        #expect(p.createdAt == T0 && p.lastActiveAt == T0 + 7 && p.planPath == "plan.md", "repairs those columns only")
        // repo moved (relocateRepo): the mirror follows on the next ensure
        try s.updateRepoPath(id: "r1", path: "/new/pay")
        #expect(try s.ensureThrowaway(repoId: "r1", now: T0 + 200).worktreePath == "/new/pay")
        #expect(try s.project(id: "throwaway:r1")?.worktreePath == "/new/pay")
    }

    @Test func ensureLeavesSessionsAlone() throws {
        let s = try twStore()
        try s.insert(Project(id: "throwaway:r1", repoId: "r1", name: "Old", status: .archived, createdAt: T0, lastActiveAt: T0))
        try addSession(s, "s1", "throwaway:r1", start: T0, state: .working)
        try addSession(s, "s2", "throwaway:r1", start: T0 + 1, end: T0 + 2, parent: "s1")
        let before = try twDump(s, "sessions")
        try s.ensureThrowaway(repoId: "r1", now: T0 + 50)
        #expect(try twDump(s, "sessions") == before)
    }

    @Test func ensureUnknownRepoThrowsNotFound() throws {
        let s = try twStore()
        #expect(throws: StoreError.notFound("nope")) { try s.ensureThrowaway(repoId: "nope", now: T0) }
        #expect(try s.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM projects") } == 0)
    }

    @Test func storeInitAndSampleCreateNoThrowaway() throws {
        let s = try memStore()
        #expect(try s.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM projects") } == 0)
        try s.loadSampleData(now: T0)
        #expect(try s.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM projects WHERE id LIKE 'throwaway:%'") } == 0)
        let snap = try s.sidebarSnapshot(now: T0)
        #expect(!snap.groups.flatMap(\.live).contains { $0.project.isThrowaway })
    }

    @Test func onePerRepoTwoReposTwoRows() throws {
        let s = try twStore()
        let a = try s.ensureThrowaway(repoId: "r1", now: T0), b = try s.ensureThrowaway(repoId: "r2", now: T0)
        try s.ensureThrowaway(repoId: "r1", now: T0 + 1); try s.ensureThrowaway(repoId: "r2", now: T0 + 1)
        #expect(a.id == "throwaway:r1" && b.id == "throwaway:r2" && b.worktreePath == "/code/web")
        #expect(try s.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM projects") } == 2)
    }

    /// A seeded v1 file: every table is byte-identical afterwards except `projects`, which gains exactly the one new row.
    @Test func existingV1DatabaseOnlyGainsOneProjectsRow() throws {
        let dir = NSTemporaryDirectory() + "wheelhouse-tw-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let s = try WheelhouseStore(path: dir + "/v1.sqlite")
        try addRepoRow(s, "r1", "pay", path: "/code/pay")
        try addProjectRow(s, "p1", repo: "r1", branch: "b", worktree: "/code/pay-b")
        try addSession(s, "s1", "p1", start: T0)
        try s.recordEvent(sessionId: "s1", kind: "working", payloadJSON: "{}", at: T0 + 1)
        try s.addTodo(text: "todo", repoId: "r1", projectId: "p1", id: "t1", now: T0)
        _ = try s.addApprovalRule(command: "ls", id: "ar1", now: T0)
        let tables = try twTables(s)
        #expect(["approval_rules", "pending_approvals", "projects", "repos", "session_events", "sessions", "todos"].allSatisfy(tables.contains))
        let master = try s.db.read { try Row.fetchAll($0, sql: "SELECT type, name, sql FROM sqlite_master ORDER BY name").map { String(describing: $0) } }
        let before = Dictionary(uniqueKeysWithValues: try tables.map { ($0, try twDump(s, $0)) })

        let created = try s.ensureThrowaway(repoId: "r1", now: T0 + 9)
        #expect(created.id == "throwaway:r1")
        let masterAfter = try s.db.read { try Row.fetchAll($0, sql: "SELECT type, name, sql FROM sqlite_master ORDER BY name").map { String(describing: $0) } }
        #expect(masterAfter == master, "schema untouched")
        #expect(try twTables(s) == tables)
        for t in tables {
            let after = try twDump(s, t)
            if t == "projects" { #expect(after.count == before[t]!.count + 1 && Array(after.prefix(before[t]!.count)) == before[t]!) }
            else { #expect(after == before[t]!, "\(t) must not change") }
        }
    }
}
