import Foundation
import GRDB

public enum MoveSessionError: Error, Equatable, Sendable { case notInThrowaway, notTopLevel, wrongRepo, targetNotLive, targetIsThrowaway }

// Contract mt.md section 1: one write transaction each.
extension WheelhouseStore {
    /// Creates or repairs the repo's throwaway row (name/status/path/branch only). No write when already correct.
    @discardableResult public func ensureThrowaway(repoId: String, now: Int) throws -> Project {
        try db.write { db in
            guard let repo = try Repo.fetchOne(db, key: repoId) else { throw StoreError.notFound(repoId) }
            let id = Throwaway.projectID(forRepo: repoId)
            guard var p = try Project.fetchOne(db, key: id) else {
                let p = Project(id: id, repoId: repoId, name: Throwaway.displayName, branch: nil, worktreePath: repo.path, createdAt: now, lastActiveAt: now)
                try p.insert(db)
                return p
            }
            if p.name != Throwaway.displayName || p.status != .live || p.worktreePath != repo.path || p.branch != nil {
                p.name = Throwaway.displayName; p.status = .live; p.worktreePath = repo.path; p.branch = nil
                try db.execute(sql: "UPDATE projects SET name = ?, status = 'live', worktree_path = ?, branch = NULL WHERE id = ?",
                               arguments: [p.name, repo.path, id])
            }
            return p
        }
    }

    /// Re-parent only: session tree -> target project; cwd untouched.
    public func moveSession(id: String, toProject: String, now: Int) throws {
        try db.write { db in
            guard let s = try Session.fetchOne(db, key: id) else { throw StoreError.notFound(id) }
            guard Throwaway.isThrowaway(projectID: s.projectId) else { throw MoveSessionError.notInThrowaway }
            guard s.parentSessionId == nil else { throw MoveSessionError.notTopLevel }
            guard let target = try Project.fetchOne(db, key: toProject) else { throw StoreError.notFound(toProject) }
            guard !target.isThrowaway else { throw MoveSessionError.targetIsThrowaway }
            guard let from = try Project.fetchOne(db, key: s.projectId), from.repoId == target.repoId else { throw MoveSessionError.wrongRepo }
            guard target.status == .live else { throw MoveSessionError.targetNotLive }
            let ids = try Self.descendants(db, id)
            let marks = ids.map { _ in "?" }.joined(separator: ",")
            try db.execute(sql: "UPDATE sessions SET project_id = ? WHERE id IN (\(marks))", arguments: StatementArguments([toProject] + ids))
            try db.execute(sql: "UPDATE projects SET last_active_at = ? WHERE id = ?", arguments: [now, toProject])
        }
    }
}
