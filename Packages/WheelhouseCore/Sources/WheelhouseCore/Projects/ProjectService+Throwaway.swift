import Foundation

// Contract mt.md section 2. Read-only git: inspectRepo + status only.
extension ProjectService {
    public func ensureThrowaway(repoId: String) async throws -> Project {
        guard let repo = try store.repo(id: repoId) else { throw StoreError.notFound(repoId) }
        let info = try await git.inspectRepo(at: repo.path)
        guard ProcessGitWorktree.realpath(info.path) == ProcessGitWorktree.realpath(repo.path) else { throw ProjectError.notMainCheckout(path: repo.path) }
        return try store.ensureThrowaway(repoId: repoId, now: now())
    }

    public func mainCheckoutStatus(repoId: String) async -> WorktreeStatus {
        guard let repo = try? store.repo(id: repoId) else { return WorktreeStatus(health: .repoMissing) }
        let s = await git.status(repoPath: repo.path, branch: nil, worktreePath: repo.path)
        return s.health == .worktreeMissing || s.health == .branchMissing ? WorktreeStatus(health: .repoMissing) : s
    }
}
