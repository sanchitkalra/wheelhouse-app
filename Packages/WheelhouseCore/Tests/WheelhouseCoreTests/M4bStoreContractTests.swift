import Foundation
import Testing
import GRDB
@testable import WheelhouseCore

// docs/contracts/m4b.md: WheelhouseCore API (deleteSession, empty sessions, setTodoProject, archivedProjects).

private func count(_ s: WheelhouseStore, _ table: String, _ whereSQL: String = "1=1") throws -> Int {
    try s.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM \(table) WHERE \(whereSQL)") ?? -1 }
}
private func addApproval(_ s: WheelhouseStore, _ id: String, session: String) throws {
    try s.db.write { try $0.execute(sql: "INSERT INTO pending_approvals (id, session_id, tool, created_at) VALUES (?, ?, 'Bash', ?)", arguments: [id, session, T0]) }
}
private func titled(_ s: WheelhouseStore, _ id: String, _ title: String, project: String = "p1", end: Int? = nil, parent: String? = nil) throws {
    try s.insert(Session(id: id, projectId: project, title: title, cwd: "/tmp", parentSessionId: parent, startedAt: T0, endedAt: end))
}

@Suite struct M4bStoreContractTests {

    // MARK: deleteSession
    @Test func deleteSessionRemovesEventsApprovalsChildrenAndKeepsTodos() throws {
        let s = try baseStore()
        try titled(s, "a", "x"); try titled(s, "kid", "k", parent: "a"); try titled(s, "grand", "g", parent: "kid"); try titled(s, "other", "o")
        for id in ["a", "kid", "grand", "other"] { try s.recordEvent(sessionId: id, kind: "working", payloadJSON: nil, at: T0); try addApproval(s, "ap-\(id)", session: id) }
        try s.addTodo(text: "keep me", projectId: "p1", id: "t1", now: T0)
        try s.deleteSession(id: "a")
        #expect(try s.session(id: "a") == nil && s.session(id: "kid") == nil && s.session(id: "grand") == nil)
        #expect(try s.session(id: "other") != nil)
        #expect(try count(s, "session_events") == 1 && count(s, "session_events", "session_id = 'other'") == 1)
        #expect(try count(s, "pending_approvals") == 1 && count(s, "pending_approvals", "session_id = 'other'") == 1)
        #expect(try s.todos(projectId: "p1").map(\.id) == ["t1"])
        #expect(try s.project(id: "p1") != nil)
    }

    @Test func deleteMissingSessionIsHarmless() throws {
        let s = try baseStore()
        try titled(s, "a", "x")
        try s.deleteSession(id: "nope")
        #expect(try s.session(id: "a") != nil)
    }

    // MARK: isEmptySession
    /// Empty = exact default title + a `sessionStarted` event + no `working` event.
    private func started(_ s: WheelhouseStore, _ id: String) throws { try s.recordEvent(sessionId: id, kind: "sessionStarted", payloadJSON: nil, at: T0) }

    @Test func emptyMeansExactDefaultTitleStartedEventAndNoWorking() throws {
        let s = try baseStore()
        for (i, t) in ["Claude Code 1", "Codex 2", "Pi 3", "Fake agent 4", "Claude Code 12"].enumerated() {
            try titled(s, "d\(i)", t); try started(s, "d\(i)")
            #expect(try s.isEmptySession(id: "d\(i)"), "\(t)")
        }
        try titled(s, "prompted", "Claude Code 5"); try started(s, "prompted"); try s.recordEvent(sessionId: "prompted", kind: "working", payloadJSON: nil, at: T0)
        #expect(try !s.isEmptySession(id: "prompted"))
        #expect(try !s.isEmptySession(id: "missing"))
    }

    @Test func sessionsWithoutStartedEventAreNeverEmpty() throws {
        let s = try baseStore()
        try titled(s, "noEvents", "Claude Code 1")                                   // hooks may never have worked (Codex, Pi, ...)
        try titled(s, "idleOnly", "Claude Code 2"); try s.recordEvent(sessionId: "idleOnly", kind: "idle", payloadJSON: nil, at: T0)
        #expect(try !s.isEmptySession(id: "noEvents") && !s.isEmptySession(id: "idleOnly"))
    }

    @Test func nonDefaultTitlesAreNeverEmpty() throws {
        let s = try baseStore()
        for (i, t) in ["Claude Code 3 fix auth", "Sessions refactor", "Session abc", "Claude Code", "Claude Code 3a", "Claude Code  3", "claude code 1",
                       "Fix bug", "Pi", "Codex 1 x", "Fake agent"].enumerated() {
            try titled(s, "n\(i)", t); try started(s, "n\(i)")
            #expect(try !s.isEmptySession(id: "n\(i)"), "\(t)")
        }
    }

    @Test func deleteSessionIfEmptyIsConditionalAndReturnsWhetherItDeleted() throws {
        let s = try baseStore()
        try titled(s, "e", "Claude Code 1"); try started(s, "e"); try addApproval(s, "ap", session: "e")
        try titled(s, "w", "Claude Code 2"); try started(s, "w"); try s.recordEvent(sessionId: "w", kind: "working", payloadJSON: nil, at: T0)
        try titled(s, "bare", "Claude Code 3")
        #expect(try s.deleteSessionIfEmpty(id: "w") == false && s.session(id: "w") != nil && count(s, "session_events", "session_id = 'w'") == 2)
        #expect(try s.deleteSessionIfEmpty(id: "bare") == false && s.session(id: "bare") != nil)
        #expect(try s.deleteSessionIfEmpty(id: "missing") == false)
        #expect(try s.deleteSessionIfEmpty(id: "e") == true)
        #expect(try s.session(id: "e") == nil && count(s, "session_events", "session_id = 'e'") == 0 && count(s, "pending_approvals", "session_id = 'e'") == 0)
        #expect(try s.deleteSessionIfEmpty(id: "e") == false)
    }

    @Test func descendantSessionIdsRootFirstIncludingGrandchildren() throws {
        let s = try baseStore()
        try titled(s, "a", "x"); try titled(s, "k", "x", parent: "a"); try titled(s, "g", "x", parent: "k"); try titled(s, "z", "x")
        let ids = try s.descendantSessionIds(of: "a")
        #expect(ids.first == "a" && Set(ids) == ["a", "k", "g"])
        #expect(try s.descendantSessionIds(of: "nope").isEmpty)
    }

    // MARK: clearEmptySessions
    private func clearFixture() throws -> WheelhouseStore {
        let s = try baseStore(); try addProjectRow(s, "p2")
        func ev(_ id: String, _ kinds: String...) throws { for k in kinds { try s.recordEvent(sessionId: id, kind: k, payloadJSON: nil, at: T0) } }
        try titled(s, "e1", "Claude Code 1", end: T0 + 1); try ev("e1", "sessionStarted")                  // ended + empty: cleared
        try titled(s, "e2", "Codex 1", project: "p2", end: T0 + 1); try ev("e2", "sessionStarted")         // other project
        try titled(s, "open", "Claude Code 2"); try ev("open", "sessionStarted")                           // open: kept
        try titled(s, "prompted", "Claude Code 3", end: T0 + 1); try ev("prompted", "sessionStarted", "working")
        try titled(s, "renamed", "Fix bug", end: T0 + 1); try ev("renamed", "sessionStarted")
        try titled(s, "noEvents", "Claude Code 4", end: T0 + 1)                                            // no proof hooks worked
        return s
    }
    private let keepers = ["open", "prompted", "renamed", "noEvents"]
    @Test func clearEmptyForProjectOnlyTouchesEndedEmptyOfThatProject() throws {
        let s = try clearFixture()
        #expect(try s.clearEmptySessions(projectId: "p1") == 1)
        #expect(try s.session(id: "e1") == nil)
        for id in keepers + ["e2"] { #expect(try s.session(id: id) != nil, "\(id) must stay") }
        #expect(try s.clearEmptySessions(projectId: "p1") == 0)   // idempotent
    }
    @Test func clearEmptyNilProjectMeansAllProjects() throws {
        let s = try clearFixture()
        #expect(try s.clearEmptySessions(projectId: nil) == 2)
        #expect(try s.session(id: "e1") == nil && s.session(id: "e2") == nil)
        for id in keepers { #expect(try s.session(id: id) != nil) }
    }
    @Test func clearEmptyNeverTouchesExcludedIds() throws {
        let s = try clearFixture()
        #expect(try s.clearEmptySessions(projectId: nil, excluding: ["e1"]) == 1)
        #expect(try s.session(id: "e1") != nil && s.session(id: "e2") == nil)
        #expect(try s.clearEmptySessions(projectId: nil, excluding: ["e1", "e2"]) == 0)
    }

    // MARK: setTodoProject
    @Test func linkSetsProjectAndFollowsProjectRepo() throws {
        let s = try baseStore(); try addRepoRow(s, "r2"); try addProjectRow(s, "p2", repo: "r2")
        try s.addTodo(text: "t", repoId: "r1", id: "t1", now: T0)
        try s.setTodoProject(id: "t1", projectId: "p2")
        let sec = try s.db.read { try Row.fetchOne($0, sql: "SELECT project_id, repo_id FROM todos WHERE id='t1'") }
        #expect(sec?["project_id"] == "p2" && sec?["repo_id"] == "r2")
    }
    @Test func unlinkKeepsRepo() throws {
        let s = try baseStore()
        try s.addTodo(text: "t", repoId: "r1", projectId: "p1", id: "t1", now: T0)
        try s.setTodoProject(id: "t1", projectId: nil)
        let row = try s.db.read { try Row.fetchOne($0, sql: "SELECT project_id, repo_id FROM todos WHERE id='t1'") }
        #expect(row?["project_id"] == (nil as String?) && row?["repo_id"] == "r1")
    }
    @Test func setTodoProjectUnknownTodoThrowsNotFound() throws {
        let s = try baseStore()
        #expect(throws: StoreError.notFound("zzz")) { try s.setTodoProject(id: "zzz", projectId: "p1") }
    }

    // MARK: archivedProjects(search:)
    private func archiveFixture() throws -> WheelhouseStore {
        let s = try memStore()
        try addRepoRow(s, "r1", "payments"); try addRepoRow(s, "r2", "Web")
        try addProjectRow(s, "a", repo: "r1", status: .archived, active: T0 + 5, branch: "kyc-retry", name: "Bio KYC")
        try addProjectRow(s, "b", repo: "r2", status: .archived, active: T0 + 9, branch: nil, name: "Landing")
        try addProjectRow(s, "live", repo: "r1", status: .live, active: T0 + 50, branch: "kyc-live", name: "Bio Live")
        try addSession(s, "s1", "a", start: T0); try addSession(s, "s2", "a", start: T0 + 1)
        return s
    }
    @Test func archivedSearchEmptyReturnsAllArchivedNewestFirstWithCounts() throws {
        let s = try archiveFixture()
        let rows = try s.archivedProjects(search: "")
        #expect(rows.map(\.id) == ["b", "a"])
        #expect(rows[1].sessionCount == 2 && rows[0].sessionCount == 0)
        #expect(rows[1].repoName == "payments" && rows[1].repoId == "r1" && rows[1].branch == "kyc-retry" && rows[1].lastActiveAt == T0 + 5)
        #expect(try s.archivedProjects(search: "   ").count == 2)
    }
    @Test func archivedSearchMatchesNameRepoBranchCaseInsensitiveAndTrimmed() throws {
        let s = try archiveFixture()
        #expect(try s.archivedProjects(search: "  bio ").map(\.id) == ["a"])        // name, live excluded
        #expect(try s.archivedProjects(search: "WEB").map(\.id) == ["b"])           // repo name
        #expect(try s.archivedProjects(search: "Kyc-RETRY").map(\.id) == ["a"])     // branch
        #expect(try s.archivedProjects(search: "pay").map(\.id) == ["a"])
        #expect(try s.archivedProjects(search: "zzz").isEmpty)
    }
}
