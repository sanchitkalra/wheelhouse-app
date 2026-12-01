import Foundation
import Testing
import GRDB
@testable import WheelhouseCore

// M4c C2(b): WheelhouseStore.removeSampleData() deletes exactly what loadSampleData inserts and never real rows.

private func n(_ s: WheelhouseStore, _ table: String, _ whereSQL: String = "1=1") throws -> Int {
    try s.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM \(table) WHERE \(whereSQL)") ?? -1 }
}
private func total(_ s: WheelhouseStore) throws -> Int {
    try ["repos", "projects", "sessions", "session_events", "pending_approvals", "todos"].reduce(0) { try $0 + n(s, $1) }
}
private let now = 1_800_000_000

/// Sample data + a real repo/project/session/todo with non-sample ids (and an event on the real session).
private func seeded() throws -> WheelhouseStore {
    let s = try WheelhouseStore(path: nil)
    try s.loadSampleData(now: now)
    try s.insert(Repo(id: "real-r", name: "mine", path: "/real/mine", createdAt: 1))
    try s.insert(Project(id: "real-p", repoId: "real-r", name: "Mine", createdAt: 1, lastActiveAt: 1))
    try s.insert(Session(id: "real-s", projectId: "real-p", title: "x", cwd: "/", startedAt: 1))
    try s.recordEvent(sessionId: "real-s", kind: "working", payloadJSON: nil, at: 2)
    try s.addTodo(text: "real todo", repoId: "real-r", projectId: "real-p", id: "real-t", now: 1)
    return s
}

@Suite struct RemoveSampleDataTests {
    @Test func removesEverySampleRowAndKeepsRealOnes() throws {
        let s = try seeded()
        // events + approvals attached to sample sessions must go too
        try s.recordEvent(sessionId: "s-kyc", kind: "working", payloadJSON: nil, at: now)
        try s.recordEvent(sessionId: "s-recon", kind: "working", payloadJSON: nil, at: now)
        try s.db.write { try $0.execute(sql: "INSERT INTO pending_approvals (id, session_id, tool, created_at) VALUES ('ap1','s-kyc','Bash',1)") }
        let before = try total(s)
        let removed = try s.removeSampleData()

        #expect(try n(s, "repos") == 1 && s.repo(id: "real-r") != nil)
        #expect(try n(s, "projects") == 1 && s.project(id: "real-p") != nil)          // incl. every 'Archived N'
        #expect(try n(s, "projects", "name LIKE 'Archived %'") == 0)
        #expect(try n(s, "sessions") == 1 && s.session(id: "real-s") != nil)
        #expect(try n(s, "session_events") == 1 && n(s, "session_events", "session_id = 'real-s'") == 1)
        #expect(try n(s, "pending_approvals") == 0)
        #expect(try s.todos(projectId: "real-p").map(\.id) == ["real-t"])
        for id in ["t1", "t2", "t3", "t4", "t5"] { #expect(try n(s, "todos", "id = '\(id)'") == 0) }
        #expect(try n(s, "todos") == 1)
        let after = try total(s)
        #expect(removed > 0 && removed == before - after)                             // count == rows actually deleted
    }

    @Test func idempotentAndNoopOnEmptyStore() throws {
        let s = try seeded()
        _ = try s.removeSampleData()
        let after = try total(s)
        #expect(try s.removeSampleData() == 0 && total(s) == after)
        let empty = try WheelhouseStore(path: nil)
        #expect(try empty.removeSampleData() == 0)
    }

    @Test func reloadAfterRemoveRestoresSample() throws {
        let s = try seeded()
        _ = try s.removeSampleData()
        try s.loadSampleData(now: now)
        #expect(try s.sidebarSnapshot(now: now).groups.count == 4 && s.session(id: "real-s") != nil)
    }

    @Test func refusesToDeleteSampleProjectsARealSessionOrTodoPointsAt() throws {
        let s = try seeded()
        try s.insert(Session(id: "mine-on-kyc", projectId: "p-kyc", title: "x", cwd: "/", startedAt: 1))   // real session on a sample project
        try s.addTodo(text: "mine on sdui", projectId: "p-sdui", id: "mine-t", now: 1)                      // real todo linked to a sample project
        try s.removeSampleData()
        #expect(try s.project(id: "p-kyc") != nil && s.project(id: "p-sdui") != nil)
        #expect(try s.session(id: "mine-on-kyc") != nil && n(s, "todos", "id = 'mine-t'") == 1)
        #expect(try s.repo(id: "r-pay") != nil && s.repo(id: "r-mob") != nil)         // their repos stay too
        #expect(try s.project(id: "p-recon") == nil && s.project(id: "p-otp") == nil)  // unrelated sample projects still go
        #expect(try s.session(id: "s-kyc") == nil)                                     // the sample session itself is removed
    }

    @Test func aRealTodoTaggedToASampleRepoKeepsTheRepo() throws {
        let s = try seeded()
        try s.addTodo(text: "tagged", repoId: "r-onb", id: "tag", now: 1)
        try s.removeSampleData()
        #expect(try s.repo(id: "r-onb") != nil && s.repo(id: "r-pay") == nil)
    }
}
