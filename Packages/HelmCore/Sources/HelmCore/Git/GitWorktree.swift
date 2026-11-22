import Foundation

public struct RepoInfo: Equatable, Sendable {
    public var path: String            // canonical (realpath) MAIN worktree root; what repos.path stores
    public var name: String
    public var currentBranch: String?  // nil = detached
    public var defaultBranch: String?  // nil if empty repo
    public var worktreeCount: Int = 1  // linked worktrees + the main one
    public var requestedPath: String?  // the path asked for; differs from `path` when it was a linked worktree
    public init(path: String, name: String, currentBranch: String? = nil, defaultBranch: String? = nil,
                worktreeCount: Int = 1, requestedPath: String? = nil) {
        self.path = path; self.name = name; self.currentBranch = currentBranch; self.defaultBranch = defaultBranch
        self.worktreeCount = worktreeCount; self.requestedPath = requestedPath
    }
}

public struct WorktreeRequest: Equatable, Sendable {
    public var repoPath: String, branch: String, worktreePath: String
    public var baseBranch: String?
    public init(repoPath: String, branch: String, worktreePath: String, baseBranch: String? = nil) {
        self.repoPath = repoPath; self.branch = branch; self.worktreePath = worktreePath; self.baseBranch = baseBranch
    }
}
public struct WorktreeInfo: Equatable, Sendable {
    public var branch: String, path: String, baseBranch: String
    public init(branch: String, path: String, baseBranch: String) { self.branch = branch; self.path = path; self.baseBranch = baseBranch }
}

public enum WorktreeHealth: Equatable, Sendable {
    case ok, repoMissing, notAGitRepo, worktreeMissing, branchMissing
}
public struct WorktreeStatus: Equatable, Sendable {
    public var health: WorktreeHealth
    public var branch: String?
    public var isDirty: Bool
    public var ahead: Int?, behind: Int?
    public init(health: WorktreeHealth, branch: String? = nil, isDirty: Bool = false, ahead: Int? = nil, behind: Int? = nil) {
        self.health = health; self.branch = branch; self.isDirty = isDirty; self.ahead = ahead; self.behind = behind
    }
}

public protocol GitWorktree: Sendable {
    func inspectRepo(at path: String) async throws -> RepoInfo
    func listBranches(repoPath: String) async throws -> [String]
    func preflight(_ r: WorktreeRequest) async -> [GitWorktreeError]
    func createWorktree(_ r: WorktreeRequest) async throws -> WorktreeInfo
    func status(repoPath: String, branch: String?, worktreePath: String?) async -> WorktreeStatus
    func restoreWorktree(repoPath: String, branch: String, worktreePath: String) async throws
    func removeWorktree(repoPath: String, worktreePath: String, deleteBranch: Bool) async throws
}
