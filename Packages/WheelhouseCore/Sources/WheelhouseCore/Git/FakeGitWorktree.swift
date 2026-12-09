import Foundation

/// In-memory GitWorktree for WheelhouseShell tests/snapshots. Lenient: unknown repos/paths are fine unless configured otherwise.
public final class FakeGitWorktree: GitWorktree, @unchecked Sendable {
    private let lock = NSLock()
    private var _repos: [String: RepoInfo] = [:], _branches: [String: [String]] = [:]
    private var _existingPaths: Set<String> = [], _statuses: [String: WorktreeStatus] = [:]
    private var _linked: [String: String] = [:]
    private var _failNext: GitWorktreeError?, _calls: [String] = []

    public var repos: [String: RepoInfo] { get { sync { _repos } } set { sync { _repos = newValue } } }
    public var branches: [String: [String]] { get { sync { _branches } } set { sync { _branches = newValue } } }
    public var existingPaths: Set<String> { get { sync { _existingPaths } } set { sync { _existingPaths = newValue } } }
    public var statuses: [String: WorktreeStatus] { get { sync { _statuses } } set { sync { _statuses = newValue } } }
    /// Linked worktree path -> its main checkout path (a key of `repos`). inspectRepo resolves these to the main repo.
    public var linkedWorktrees: [String: String] { get { sync { _linked } } set { sync { _linked = newValue } } }
    public var failNext: GitWorktreeError? { get { sync { _failNext } } set { sync { _failNext = newValue } } }
    public var calls: [String] { sync { _calls } }
    public init() {}

    /// T3: main checkout = the configured repo path (fake has no symlinks).
    private func isMain(_ repoPath: String, _ worktreePath: String) -> Bool {
        worktreePath == repoPath || worktreePath == (repos[linkedWorktrees[repoPath] ?? repoPath]?.path ?? repoPath)
    }
    private func sync<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    private func takeFailure() -> GitWorktreeError? { sync { defer { _failNext = nil }; return _failNext } }

    public func inspectRepo(at path: String) async throws -> RepoInfo {
        if let e = takeFailure() { throw e }
        guard var r = repos[linkedWorktrees[path] ?? path] else { throw GitWorktreeError.notAGitRepo(path: path) }
        r.requestedPath = path
        r.worktreeCount = max(r.worktreeCount, 1 + linkedWorktrees.values.filter { $0 == r.path }.count)
        return r
    }
    public func listBranches(repoPath: String) async throws -> [String] {
        if let e = takeFailure() { throw e }
        return branches[repoPath] ?? []
    }
    public func preflight(_ r: WorktreeRequest) async -> [GitWorktreeError] {
        var out: [GitWorktreeError] = []
        if (branches[r.repoPath] ?? []).contains(r.branch) { out.append(.branchExists(r.branch)) }
        if isMain(r.repoPath, r.worktreePath) { out.append(.mainWorktree(path: r.worktreePath)) }
        else if existingPaths.contains(r.worktreePath) { out.append(.pathExists(r.worktreePath)) }
        return out
    }
    public func createWorktree(_ r: WorktreeRequest) async throws -> WorktreeInfo {
        if isMain(r.repoPath, r.worktreePath) { throw GitWorktreeError.mainWorktree(path: r.worktreePath) }
        if let e = takeFailure() { throw e }
        if let first = await preflight(r).first { throw first }
        let base = r.baseBranch ?? repos[r.repoPath]?.defaultBranch ?? "main"
        sync {
            _calls.append("create \(r.branch) \(r.worktreePath)")
            _branches[r.repoPath, default: []].append(r.branch)
            _existingPaths.insert(r.worktreePath)
        }
        return WorktreeInfo(branch: r.branch, path: r.worktreePath, baseBranch: base)
    }
    public func status(repoPath: String, branch: String?, worktreePath: String?) async -> WorktreeStatus {
        guard let wt = worktreePath else { return WorktreeStatus(health: .ok, branch: branch) }
        return statuses[wt] ?? WorktreeStatus(health: .ok, branch: branch)
    }
    public func restoreWorktree(repoPath: String, branch: String, worktreePath: String) async throws {
        if isMain(repoPath, worktreePath) { throw GitWorktreeError.mainWorktree(path: worktreePath) }
        if let e = takeFailure() { throw e }
        sync {
            _calls.append("restore \(branch) \(worktreePath)")
            _existingPaths.insert(worktreePath)
            _statuses[worktreePath] = WorktreeStatus(health: .ok, branch: branch)
        }
    }
    public func removeWorktree(repoPath: String, worktreePath: String, deleteBranch: Bool) async throws {
        if isMain(repoPath, worktreePath) { throw GitWorktreeError.mainWorktree(path: worktreePath) }
        if let e = takeFailure() { throw e }
        sync {
            _calls.append("remove \(worktreePath) deleteBranch=\(deleteBranch)")
            _existingPaths.remove(worktreePath)
            _statuses[worktreePath] = WorktreeStatus(health: .worktreeMissing)
        }
    }
}
