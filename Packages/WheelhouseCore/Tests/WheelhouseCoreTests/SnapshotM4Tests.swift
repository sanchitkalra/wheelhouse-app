import Foundation
import Testing
@testable import WheelhouseCore

// docs/contracts/m4.md section 3 "SidebarSnapshot changes". (Store entry point is sidebarSnapshot(now:).)
@Suite struct SnapshotM4Tests {
    private let now = T0 + 10 * 86_400

    @Test func snapshotKeepsRepoWithOnlyArchivedProjects() throws {
        let s = try memStore(); try addRepoRow(s, "r1")
        try addProjectRow(s, "a1", status: .archived); try addProjectRow(s, "a2", status: .archived)
        let g = try #require(try s.sidebarSnapshot(now: now).groups.first)
        #expect(g.repo.id == "r1" && g.live.isEmpty && g.archivedCount == 2)
    }

    @Test func snapshotHidesRepoWithNoProjects() throws {
        let s = try memStore(); try addRepoRow(s, "empty"); try addRepoRow(s, "r1"); try addProjectRow(s, "p1")
        #expect(try s.sidebarSnapshot(now: now).groups.map(\.repo.id) == ["r1"])
    }

    @Test func snapshotSortsLiveGroupsFirstThenLiveLessByName() throws {
        let s = try memStore()
        for r in ["zeta", "alpha", "mid", "stale"] { try addRepoRow(s, r) }
        try addProjectRow(s, "m1", repo: "mid", active: T0 + 10)
        try addProjectRow(s, "s1", repo: "stale", active: T0 + 5)
        try addProjectRow(s, "z1", repo: "zeta", status: .archived)
        try addProjectRow(s, "a1", repo: "alpha", status: .archived)
        #expect(try s.sidebarSnapshot(now: now).groups.map(\.repo.id) == ["mid", "stale", "alpha", "zeta"])
    }

    @Test func snapshotCountsArchivedAlongsideLive() throws {
        let s = try baseStore(); try addProjectRow(s, "a1", status: .archived)
        let g = try #require(try s.sidebarSnapshot(now: now).groups.first)
        #expect(g.live.map(\.id) == ["p1"] && g.archivedCount == 1)
    }

    @Test func snapshotTodosIncludeRecentlyDoneAfterOpen() throws {
        let s = try baseStore()
        try s.insert(Todo(id: "open-old", repoId: "r1", text: "a", createdAt: now - 5000))
        try s.insert(Todo(id: "open-new", repoId: "r1", text: "b", createdAt: now - 100))
        try s.insert(Todo(id: "done-early", repoId: "r1", text: "c", createdAt: now - 9000, doneAt: now - 3600 * 5))
        try s.insert(Todo(id: "done-late", repoId: "r1", text: "d", createdAt: now - 9000, doneAt: now - 60))
        #expect(try s.sidebarSnapshot(now: now).todos.map(\.id) == ["open-new", "open-old", "done-late", "done-early"])
    }

    @Test func snapshotDropsTodosDoneOver24h() throws {
        let s = try baseStore()
        try s.insert(Todo(id: "recent", repoId: "r1", text: "a", createdAt: now - 90_000, doneAt: now - 86_400 + 60))
        try s.insert(Todo(id: "stale", repoId: "r1", text: "b", createdAt: now - 90_000, doneAt: now - 86_400 - 60))
        #expect(try s.sidebarSnapshot(now: now).todos.map(\.id) == ["recent"])
        // row stays in the table
        #expect(try s.db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM todos") } == 2)
    }

    @Test func openTodoCountIgnoresDone() throws {
        let s = try baseStore()
        try s.insert(Todo(id: "o1", repoId: "r1", text: "a", createdAt: now - 10))
        try s.insert(Todo(id: "o2", repoId: "r1", text: "b", createdAt: now - 20))
        try s.insert(Todo(id: "d1", repoId: "r1", text: "c", createdAt: now - 30, doneAt: now - 5))
        let snap = try s.sidebarSnapshot(now: now)
        #expect(snap.todos.count == 3 && snap.openTodoCount == 2)
        #expect(SidebarSnapshot(groups: [], needsYou: [], todos: [Todo(id: "x", text: "t", createdAt: 1, doneAt: 2)]).openTodoCount == 0)
    }

    @Test func sampleSnapshotEqualityStillHolds() throws {
        let s = try memStore()
        try s.loadSampleData(now: now)
        let snap = try s.sidebarSnapshot(now: now)
        #expect(snap == SidebarSnapshot.sample(now: now).zeroingWatchers())
        #expect(SidebarSnapshot.sample(now: now).openTodoCount == 5 && snap.openTodoCount == 5)
    }
}
