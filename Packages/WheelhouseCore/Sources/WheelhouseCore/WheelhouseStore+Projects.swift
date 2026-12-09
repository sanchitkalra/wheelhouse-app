import Foundation
import GRDB

public enum StoreError: Error, Equatable, Sendable { case emptyName, emptyText, notFound(String), duplicateRepoPath(String) }

// Repo and project CRUD (docs/contracts/m4.md section 3).
extension WheelhouseStore {
    public func repos() throws -> [Repo] { try db.read { try Repo.order(Column("created_at"), Column("id")).fetchAll($0) } }
    public func repo(path: String) throws -> Repo? { try db.read { try Repo.filter(Column("path") == path).fetchOne($0) } }

    @discardableResult
    public func addRepo(path: String, name: String?, now: Int) throws -> Repo {
        try db.write { db in
            if let r = try Repo.filter(Column("path") == path).fetchOne(db) { return r }
            let n = (name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? URL(fileURLWithPath: path).lastPathComponent
            let r = Repo(id: UUID().uuidString, name: n, path: path, createdAt: now)
            try r.insert(db)
            return r
        }
    }

    public func updateRepoPath(id: String, path: String) throws {
        do {
            try db.write { db in
                try db.execute(sql: "UPDATE repos SET path = ? WHERE id = ?", arguments: [path, id])
                if db.changesCount == 0 { throw StoreError.notFound(id) }
            }
        } catch let e as DatabaseError where e.resultCode == .SQLITE_CONSTRAINT {
            throw StoreError.duplicateRepoPath(path)
        }
    }

    @discardableResult
    public func createProject(repoId: String, name: String, branch: String?, worktreePath: String?, id: String, now: Int) throws -> Project {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { throw StoreError.emptyName }
        let p = Project(id: id, repoId: repoId, name: n, branch: branch, worktreePath: worktreePath, createdAt: now, lastActiveAt: now)
        try insert(p)
        return p
    }

    public func renameProject(id: String, name: String) throws {
        if Throwaway.isThrowaway(projectID: id) { throw ProjectError.reserved }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { throw StoreError.emptyName }
        try update("UPDATE projects SET name = ? WHERE id = ?", [n, id], missing: id)
    }

    /// One transaction: archived + open sessions ended (idle). last_active_at unchanged.
    public func archiveProject(id: String, now: Int) throws {
        if Throwaway.isThrowaway(projectID: id) { throw ProjectError.reserved }
        try db.write { db in
            try db.execute(sql: "UPDATE projects SET status = 'archived' WHERE id = ?", arguments: [id])
            if db.changesCount == 0 { throw StoreError.notFound(id) }
            try db.execute(sql: "UPDATE sessions SET ended_at = ?, state = 'idle', state_reason = NULL WHERE project_id = ? AND ended_at IS NULL",
                           arguments: [now, id])
        }
    }

    public func unarchiveProject(id: String, now: Int) throws {
        try update("UPDATE projects SET status = 'live', last_active_at = ? WHERE id = ?", [now, id], missing: id)
    }

    public func archivedProjects(repoId: String?) throws -> [Project] {
        try db.read { db in
            var q = Project.filter(Column("status") == ProjectStatus.archived.rawValue).filter(sql: "substr(id,1,10) <> 'throwaway:'")
            if let repoId { q = q.filter(Column("repo_id") == repoId) }
            return try q.order(Column("last_active_at").desc, Column("id")).fetchAll(db)
        }
    }

    public func setPlanPath(id: String, _ path: String?) throws {
        try update("UPDATE projects SET plan_path = ? WHERE id = ?", [path, id], missing: id)
    }

    func update(_ sql: String, _ args: StatementArguments, missing id: String) throws {
        try db.write { db in
            try db.execute(sql: sql, arguments: args)
            if db.changesCount == 0 { throw StoreError.notFound(id) }
        }
    }
}
