import Foundation
import Testing
import GRDB
@testable import WheelhouseCore

// docs/contracts/mt.md sections 1 and 8: snapshot placement/counts/selection (Snapshot), archived lists, todo coercion (T8).

@Suite struct ThrowawaySnapshotTests {
    func ids(_ g: SidebarSnapshot.RepoGroup) -> [String] { g.live.map(\.id) }

    @Test func throwawayRowFirstInGroup() throws {
        let s = try twStore()
        try addProjectRow(s, "p1", repo: "r1", active: T0 + 100); try addProjectRow(s, "p2", repo: "r1", active: T0 + 50)
        try s.ensureThrowaway(repoId: "r1", now: T0 - 1000)   // the oldest activity of all
        let g = try #require(try s.sidebarSnapshot(now: T0 + 200).groups.first { $0.id == "r1" })
        #expect(ids(g) == ["throwaway:r1", "p1", "p2"], "first, then the usual last_active_at order")
        try s.ensureThrowaway(repoId: "r1", now: T0 + 1)
        try s.db.write { try $0.execute(sql: "UPDATE projects SET last_active_at = ? WHERE id = 'throwaway:r1'", arguments: [T0 + 5000]) }
        #expect(ids(try #require(try s.sidebarSnapshot(now: T0 + 6000).groups.first { $0.id == "r1" })).first == "throwaway:r1")
    }

    @Test func groupSortIgnoresThrowaway() throws {
        let s = try twStore()
        try addProjectRow(s, "p1", repo: "r1", active: T0 + 100); try addProjectRow(s, "p2", repo: "r2", active: T0 + 200)
        let baseline = try s.sidebarSnapshot(now: T0 + 300).groups.map(\.id)
        #expect(Set(baseline) == ["r1", "r2"])
        try s.ensureThrowaway(repoId: "r1", now: T0 + 250)
        try s.ensureThrowaway(repoId: "r2", now: T0 + 5)
        try s.db.write { try $0.execute(sql: "UPDATE projects SET last_active_at = ? WHERE id = 'throwaway:r1'", arguments: [T0 + 9999]) }
        #expect(try s.sidebarSnapshot(now: T0 + 10_000).groups.map(\.id) == baseline, "a throwaway never reorders repos")
    }

    @Test func liveCountAndProjectCountExclude() throws {
        let s = try twStore()
        try addProjectRow(s, "p1", repo: "r1"); try addProjectRow(s, "p2", repo: "r1"); try addProjectRow(s, "p3", repo: "r2")
        try s.ensureThrowaway(repoId: "r1", now: T0); try s.ensureThrowaway(repoId: "r2", now: T0)
        let snap = try s.sidebarSnapshot(now: T0)
        #expect(snap.groups.first { $0.id == "r1" }?.live.count == 3 && snap.groups.first { $0.id == "r1" }?.projectCount == 2)
        #expect(snap.groups.first { $0.id == "r2" }?.projectCount == 1)
        #expect(snap.liveCount == 3)
    }

    @Test func repoWithOnlyAThrowawayStillShowsItsGroup() throws {
        let s = try twStore()
        try s.ensureThrowaway(repoId: "r2", now: T0)
        let g = try #require(try s.sidebarSnapshot(now: T0).groups.first { $0.id == "r2" })
        #expect(ids(g) == ["throwaway:r2"] && g.projectCount == 0)
    }

    @Test func firstSelectableSkipsThrowaway() throws {
        let s = try twStore()
        try s.ensureThrowaway(repoId: "r1", now: T0 + 999)
        #expect(try s.sidebarSnapshot(now: T0).firstSelectableProjectID == nil, "only a throwaway exists: nothing selectable")
        try addProjectRow(s, "p1", repo: "r1", active: T0)
        #expect(try s.sidebarSnapshot(now: T0).firstSelectableProjectID == "p1")
        try s.ensureThrowaway(repoId: "r2", now: T0 + 5000)
        #expect(try s.sidebarSnapshot(now: T0).firstSelectableProjectID == "p1")
    }

    @Test func needsYouNameIncludesRepo() throws {
        let s = try twStore()
        try addProjectRow(s, "p1", repo: "r1", name: "Fix it")
        try s.ensureThrowaway(repoId: "r1", now: T0)
        try addSession(s, "s1", "throwaway:r1", start: T0, state: .waiting, reason: "Permission · ls")
        try addSession(s, "s2", "p1", start: T0 + 1, state: .waiting, reason: "Permission · ls")
        let items = try s.sidebarSnapshot(now: T0 + 10).needsYou
        #expect(items.first { $0.id == "s1" }?.projectName == "Throwaway · pay")
        #expect(items.first { $0.id == "s2" }?.projectName == "Fix it")
    }

    @Test func sampleSnapshotEqualityUnchanged() throws {
        let s = try memStore()
        try s.loadSampleData(now: T0)
        #expect(try s.sidebarSnapshot(now: T0) == SidebarSnapshot.sample(now: T0).zeroingWatchers())
        #expect(!SidebarSnapshot.sample(now: T0).groups.flatMap(\.live).contains { $0.project.isThrowaway })
    }

    @Test func archivedListsExcludeThrowaway() throws {
        let s = try twStore()
        // an archived throwaway can only arise from a bad row; it must still never be listed
        try s.insert(Project(id: "throwaway:r1", repoId: "r1", name: "Throwaway", worktreePath: "/code/pay", status: .archived, createdAt: T0, lastActiveAt: T0))
        try addProjectRow(s, "old", repo: "r1", status: .archived, name: "Old thing")
        try addProjectRow(s, "named", repo: "r1", status: .archived, name: "Throwaway")   // ordinary project that shares the name
        for q in ["", "Throwaway", "throw"] {
            let rows = try s.archivedProjects(search: q).map(\.id)
            #expect(!rows.contains("throwaway:r1"), "search \(q)")
        }
        #expect(try s.archivedProjects(search: "").map(\.id).sorted() == ["named", "old"])
        #expect(try s.archivedProjects(repoId: "r1").map(\.id).sorted() == ["named", "old"])
        #expect(try s.archivedProjects(repoId: nil).map(\.id).sorted() == ["named", "old"])
    }

    // MARK: T8
    func todoCols(_ s: WheelhouseStore, _ id: String) throws -> (project: String?, repo: String?) {
        let r = try #require(try s.db.read { try Row.fetchOne($0, sql: "SELECT project_id, repo_id FROM todos WHERE id = ?", arguments: [id]) })
        return (r["project_id"], r["repo_id"])
    }

    @Test func addTodoCoercesThrowawayLinkToNil() throws {
        let s = try twStore(); try s.ensureThrowaway(repoId: "r1", now: T0)
        try s.addTodo(text: "a", repoId: "r1", projectId: "throwaway:r1", id: "t1", now: T0)
        try s.addTodo(text: "b", repoId: "r1", projectId: "throwaway:never-ensured", id: "t2", now: T0)
        for id in ["t1", "t2"] { let c = try todoCols(s, id); #expect(c.project == nil && c.repo == "r1", "\(id)") }
        try addProjectRow(s, "p1", repo: "r1")
        try s.addTodo(text: "c", repoId: "r1", projectId: "p1", id: "t3", now: T0)
        #expect(try todoCols(s, "t3").project == "p1", "real projects still link")
    }

    @Test func updateTodoCoerces() throws {
        let s = try twStore(); try s.ensureThrowaway(repoId: "r1", now: T0); try addProjectRow(s, "p1", repo: "r1")
        try s.addTodo(text: "a", repoId: "r1", projectId: "p1", id: "t1", now: T0)
        try s.updateTodo(id: "t1", text: "a2", repoId: "r1", projectId: "throwaway:r1")
        let c = try todoCols(s, "t1")
        #expect(c.project == nil && c.repo == "r1")
    }

    @Test func setTodoProjectCoercesAndKeepsRepoTag() throws {
        let s = try twStore(); try s.ensureThrowaway(repoId: "r1", now: T0); try addProjectRow(s, "p1", repo: "r1")
        try s.addTodo(text: "a", repoId: "r1", projectId: "p1", id: "t1", now: T0)
        try s.setTodoProject(id: "t1", projectId: "throwaway:r1")
        let c = try todoCols(s, "t1")
        #expect(c.project == nil && c.repo == "r1", "stored as NULL, repo tag kept")
    }
}
