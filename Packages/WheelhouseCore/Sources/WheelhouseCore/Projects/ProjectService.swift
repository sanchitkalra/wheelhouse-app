import Foundation

public struct NewProjectRequest: Equatable, Sendable {
    public var name: String, repoPath: String, branch: String, worktreePath: String, baseBranch: String?
    public init(name: String, repoPath: String, branch: String, worktreePath: String, baseBranch: String? = nil) {
        self.name = name; self.repoPath = repoPath; self.branch = branch; self.worktreePath = worktreePath; self.baseBranch = baseBranch
    }
}
public struct ProjectInspection: Equatable, Sendable {
    public var status: WorktreeStatus, docs: [DocLink]
    public init(status: WorktreeStatus, docs: [DocLink]) { self.status = status; self.docs = docs }
}
public enum ProjectError: Error, Equatable, Sendable { case savedFailed(worktreePath: String), notFound(String), mustBeArchived, reserved, notMainCheckout(path: String) }

public final class ProjectService: Sendable {
    let store: WheelhouseStore
    let git: any GitWorktree
    let now: @Sendable () -> Int
    let newID: @Sendable () -> String

    public init(store: WheelhouseStore, git: any GitWorktree, now: @escaping @Sendable () -> Int = { Int(Date().timeIntervalSince1970) },
                newID: @escaping @Sendable () -> String = { UUID().uuidString }) {
        self.store = store; self.git = git; self.now = now; self.newID = newID
    }

    public func createProject(_ r: NewProjectRequest) async throws -> Project {
        let name = r.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...80).contains(name.count) else { throw StoreError.emptyName }
        // T11: never target the main checkout.
        // (No git call here: the git layer also refuses the canonical main root, covering a repoPath that is a linked worktree.)
        // case-insensitive: macOS volumes usually are, and a false refusal on a case-sensitive one is the safe side
        if ProcessGitWorktree.realpath(r.worktreePath).caseInsensitiveCompare(ProcessGitWorktree.realpath(r.repoPath)) == .orderedSame { throw ProjectError.reserved }
        let info = try await git.createWorktree(WorktreeRequest(repoPath: r.repoPath, branch: r.branch, worktreePath: r.worktreePath, baseBranch: r.baseBranch))
        // ponytail: worktree exists from here on; never delete it on a store failure.
        let repoInfo = try? await git.inspectRepo(at: r.repoPath)
        do {
            let repo = try store.addRepo(path: repoInfo?.path ?? r.repoPath, name: repoInfo?.name, now: now())
            return try store.createProject(repoId: repo.id, name: name, branch: info.branch, worktreePath: info.path, id: newID(), now: now())
        } catch {
            throw ProjectError.savedFailed(worktreePath: info.path)
        }
    }

    /// Keeps worktree and branch on disk; ends open sessions. Caller closes terminals first.
    public func archive(projectId: String) throws {
        try refuseThrowaway(projectId)
        guard try store.project(id: projectId) != nil else { throw ProjectError.notFound(projectId) }
        try store.archiveProject(id: projectId, now: now())
    }

    public func resume(projectId: String) async throws -> ProjectInspection {
        try refuseThrowaway(projectId)
        guard try store.project(id: projectId) != nil else { throw ProjectError.notFound(projectId) }
        try store.unarchiveProject(id: projectId, now: now())
        return try await inspect(projectId: projectId)
    }

    public func inspect(projectId: String) async throws -> ProjectInspection {
        let (p, repo) = try load(projectId)
        if p.isThrowaway { return ProjectInspection(status: await mainCheckoutStatus(repoId: repo.id), docs: []) }
        let status = await git.status(repoPath: repo.path, branch: p.branch, worktreePath: p.worktreePath)
        let docs = ProjectDocs.detect(worktreeRoot: p.worktreePath ?? repo.path, slug: WorktreeNaming.slug(p.name),
                                      branch: p.branch, planPath: p.planPath)
        return ProjectInspection(status: status, docs: docs)
    }

    public func recreateWorktree(projectId: String) async throws -> ProjectInspection {
        try refuseThrowaway(projectId)
        let (p, repo) = try load(projectId)
        guard let branch = p.branch, let path = p.worktreePath else { throw ProjectError.notFound(projectId) }
        switch await git.status(repoPath: repo.path, branch: branch, worktreePath: path).health {
        case .worktreeMissing: try await git.restoreWorktree(repoPath: repo.path, branch: branch, worktreePath: path)
        case .branchMissing: _ = try await git.createWorktree(WorktreeRequest(repoPath: repo.path, branch: branch, worktreePath: path, baseBranch: nil))
        default: break
        }
        return try await inspect(projectId: projectId)
    }

    public func relocateRepo(repoId: String, to path: String) async throws -> Repo {
        guard try store.repo(id: repoId) != nil else { throw StoreError.notFound(repoId) }
        let info = try await git.inspectRepo(at: path)
        try store.updateRepoPath(id: repoId, path: info.path)
        guard let r = try store.repo(id: repoId) else { throw StoreError.notFound(repoId) }
        return r
    }

    /// Explicit user action, archived projects only; leaves worktree_path/branch columns intact.
    public func removeWorktree(projectId: String, deleteBranch: Bool) async throws {
        try refuseThrowaway(projectId)
        let (p, repo) = try load(projectId)
        guard p.status == .archived else { throw ProjectError.mustBeArchived }
        guard let path = p.worktreePath else { throw ProjectError.notFound(projectId) }
        try await git.removeWorktree(repoPath: repo.path, worktreePath: path, deleteBranch: deleteBranch)
    }

    private func refuseThrowaway(_ id: String) throws { if Throwaway.isThrowaway(projectID: id) { throw ProjectError.reserved } }

    private func load(_ id: String) throws -> (Project, Repo) {
        guard let p = try store.project(id: id), let r = try store.repo(id: p.repoId) else { throw ProjectError.notFound(id) }
        return (p, r)
    }
}
