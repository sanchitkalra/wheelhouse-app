import Foundation
import GRDB

public struct ArchivedRow: Equatable, Sendable, Identifiable {
    public var id: String
    public var repoId: String, repoName: String, name: String, branch: String?
    public var lastActiveAt: Int, sessionCount: Int
    public init(id: String, repoId: String, repoName: String, name: String, branch: String?, lastActiveAt: Int, sessionCount: Int) {
        self.id = id; self.repoId = repoId; self.repoName = repoName; self.name = name; self.branch = branch
        self.lastActiveAt = lastActiveAt; self.sessionCount = sessionCount
    }
}

// docs/contracts/m4b.md: session removal, empty sessions, todo re-linking, archive search.
extension WheelhouseStore {
    /// Exactly the app's own default titles, "<Base> <N>": "Claude Code 2", "Codex 1", "Pi 3", "Fake agent 1".
    /// (Not "Claude Code 3 fix auth", not a user title that merely starts the same way.)
    static let defaultTitleSQL = ["Claude Code", "Codex", "Pi", "Fake agent"]
        .map { "(s.title GLOB '\($0) [0-9]*' AND s.title NOT GLOB '\($0) *[^0-9]*')" }.joined(separator: " OR ").wrapped
    /// Empty = hooks provably worked for this session (a `sessionStarted` event exists, so agents without hooks are never "empty"),
    /// no prompt ever arrived (no `working` event) and the title was never changed.
    static let emptySQL = """
        \(defaultTitleSQL) AND EXISTS (SELECT 1 FROM session_events e WHERE e.session_id = s.id AND e.kind = 'sessionStarted')
        AND NOT EXISTS (SELECT 1 FROM session_events e WHERE e.session_id = s.id AND e.kind = 'working')
        """

    /// The session and all its descendants, root first.
    public func descendantSessionIds(of id: String) throws -> [String] {
        try db.read { try Self.descendants($0, id) }
    }
    static func descendants(_ db: Database, _ id: String) throws -> [String] {
        try String.fetchAll(db, sql: """
            WITH RECURSIVE t(id) AS (SELECT id FROM sessions WHERE id = ?
              UNION SELECT s.id FROM sessions s JOIN t ON s.parent_session_id = t.id) SELECT id FROM t
            """, arguments: [id])
    }
    private static func deleteTree(_ db: Database, _ id: String) throws {
        let ids = try descendants(db, id)
        guard !ids.isEmpty else { return }
        let marks = ids.map { _ in "?" }.joined(separator: ",")
        let args = StatementArguments(ids)
        try db.execute(sql: "DELETE FROM session_events WHERE session_id IN (\(marks))", arguments: args)
        try db.execute(sql: "DELETE FROM pending_approvals WHERE session_id IN (\(marks))", arguments: args)
        try db.execute(sql: "DELETE FROM sessions WHERE id IN (\(marks))", arguments: args)   // one statement: FK checked at its end
    }

    /// One transaction: events, approvals, child sessions (any depth), then the session. Todos are untouched.
    public func deleteSession(id: String) throws { try db.write { try Self.deleteTree($0, id) } }

    public func isEmptySession(id: String) throws -> Bool {
        try db.read { db in
            try Bool.fetchOne(db, sql: "SELECT \(Self.emptySQL) FROM sessions s WHERE s.id = ?", arguments: [id]) ?? false
        }
    }

    /// Check and delete in ONE transaction (wheelhoused writes from another process: a prompt arriving in between keeps the session).
    @discardableResult
    public func deleteSessionIfEmpty(id: String) throws -> Bool {
        try db.write { db in
            guard try Bool.fetchOne(db, sql: "SELECT \(Self.emptySQL) FROM sessions s WHERE s.id = ?", arguments: [id]) == true else { return false }
            try Self.deleteTree(db, id); return true
        }
    }

    /// Ended + empty only, never `excluding` ids (tabs the app still shows); nil = all projects. One transaction.
    @discardableResult
    public func clearEmptySessions(projectId: String?, excluding: Set<String> = []) throws -> Int {
        try db.write { db in
            let ids = try String.fetchAll(db, sql: "SELECT s.id FROM sessions s WHERE s.ended_at IS NOT NULL AND \(Self.emptySQL) AND (? IS NULL OR s.project_id = ?)",
                                          arguments: [projectId, projectId]).filter { !excluding.contains($0) }
            for id in ids { try Self.deleteTree(db, id) }
            return ids.count
        }
    }

    /// Re-link; unlinking keeps repo_id, linking sets repo_id to the project's repo.
    public func setTodoProject(id: String, projectId: String?) throws {
        if let projectId = Self.noThrowaway(projectId) {
            try update("UPDATE todos SET project_id = ?, repo_id = (SELECT repo_id FROM projects WHERE id = ?) WHERE id = ?",
                       [projectId, projectId, id], missing: id)
        } else {
            try update("UPDATE todos SET project_id = NULL WHERE id = ?", [id], missing: id)
        }
    }

    public func archivedProjects(search: String) throws -> [ArchivedRow] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT p.id, p.repo_id, r.name AS repo_name, p.name, p.branch, p.last_active_at,
                       (SELECT COUNT(*) FROM sessions s WHERE s.project_id = p.id) AS n
                FROM projects p JOIN repos r ON r.id = p.repo_id WHERE p.status = 'archived' AND substr(p.id,1,10) <> 'throwaway:'
                ORDER BY p.last_active_at DESC, p.id
                """).map { ArchivedRow(id: $0["id"], repoId: $0["repo_id"], repoName: $0["repo_name"], name: $0["name"], branch: $0["branch"],
                                       lastActiveAt: $0["last_active_at"], sessionCount: $0["n"]) }
                .filter { q.isEmpty || [$0.name, $0.repoName, $0.branch ?? ""].contains { $0.lowercased().contains(q) } }
        }
    }
}

extension WheelhouseStore {
    /// Latest project activity of a repo (nil when it has no projects).
    func lastActivity(repoId: String) throws -> Int? {
        try db.read { try Int.fetchOne($0, sql: "SELECT MAX(last_active_at) FROM projects WHERE repo_id = ?", arguments: [repoId]) }
    }
}

private extension String { var wrapped: String { "(" + self + ")" } }
