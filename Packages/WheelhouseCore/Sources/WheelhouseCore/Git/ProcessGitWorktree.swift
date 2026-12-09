import Foundation

/// Shells out to git (`-C <dir>`, argument arrays, no shell, no --force). Runs off the main actor.
public final class ProcessGitWorktree: GitWorktree {
    let gitPath: String
    public init(gitPath: String = "/usr/bin/git") { self.gitPath = gitPath }

    // MARK: plumbing
    struct Out { var ok: Bool; var text: String; var err: String }

    func git(_ dir: String, _ args: [String]) async throws -> Out {
        guard FileManager.default.isExecutableFile(atPath: gitPath) else { throw GitWorktreeError.gitNotFound }
        let r = await ProcessRunner.run(gitPath, ["-C", dir] + args, env: ["GIT_TERMINAL_PROMPT": "0", "LC_ALL": "C", "GIT_OPTIONAL_LOCKS": "0"], timeout: 30)
        if r.launchFailed { throw GitWorktreeError.gitNotFound }
        if r.timedOut { throw GitWorktreeError.gitFailed(stderr: "timed out") }
        return Out(ok: r.status == 0, text: r.stdout.trimmingCharacters(in: .whitespacesAndNewlines), err: Self.clip(r.stderr))
    }
    /// Run and require success.
    @discardableResult func must(_ dir: String, _ args: [String]) async throws -> String {
        let o = try await git(dir, args)
        guard o.ok else { throw GitWorktreeError.gitFailed(stderr: o.err) }
        return o.text
    }
    static func clip(_ s: String) -> String { String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000)) }
    static func realpath(_ p: String) -> String {
        guard let r = Darwin.realpath(p, nil) else { return p }
        defer { free(r) }
        return String(cString: r)
    }
    /// T3: the repo's main checkout (RepoInfo.path is already a realpath). Checked independently of git's own refusal.
    static func isMain(_ worktreePath: String, _ info: RepoInfo) -> Bool { realpath(worktreePath) == info.path }
    func isDir(_ p: String) -> Bool { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: p, isDirectory: &d) && d.boolValue }
    func branchExists(_ repo: String, _ b: String) async throws -> Bool { try await git(repo, ["show-ref", "--verify", "--quiet", "refs/heads/\(b)"]).ok }

    /// (path, branch?) for each worktree; first entry is the main one. `bare` flags a bare main.
    func worktrees(_ dir: String) async throws -> (entries: [(path: String, branch: String?)], bare: Bool) {
        let o = try await git(dir, ["worktree", "list", "--porcelain"])
        guard o.ok else {   // only git's own "not a git repository" is notAGitRepo; anything else keeps the real stderr
            throw o.err.lowercased().contains("not a git repository") ? GitWorktreeError.notAGitRepo(path: dir) : GitWorktreeError.gitFailed(stderr: o.err)
        }
        var entries: [(String, String?)] = [], bare = false
        for line in o.text.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("worktree ") { entries.append((String(line.dropFirst(9)), nil)) }
            else if line.hasPrefix("branch refs/heads/"), !entries.isEmpty { entries[entries.count - 1].1 = String(line.dropFirst(18)) }
            else if line == "bare", entries.count == 1 { bare = true }
        }
        return (entries, bare)
    }

    // MARK: GitWorktree
    public func inspectRepo(at path: String) async throws -> RepoInfo {
        guard FileManager.default.fileExists(atPath: path) else { throw GitWorktreeError.repoMissing(path: path) }
        let dir = isDir(path) ? path : URL(fileURLWithPath: path).deletingLastPathComponent().path
        let wt = try await worktrees(dir)
        guard let main = wt.entries.first, !wt.bare else { throw GitWorktreeError.notAGitRepo(path: path) }
        let root = Self.realpath(main.path)
        let hasCommits = try await git(root, ["rev-parse", "--verify", "--quiet", "HEAD"]).ok
        let cur = try await git(root, ["symbolic-ref", "--short", "-q", "HEAD"])
        let current = cur.ok && !cur.text.isEmpty ? cur.text : nil
        var def: String?
        if hasCommits {
            let o = try await git(root, ["symbolic-ref", "--short", "-q", "refs/remotes/origin/HEAD"])
            if o.ok, o.text.hasPrefix("origin/") { def = String(o.text.dropFirst(7)) }
            if def == nil { for b in ["main", "master"] where try await branchExists(root, b) { def = b; break } }
            if def == nil { def = current }
        }
        return RepoInfo(path: root, name: URL(fileURLWithPath: root).lastPathComponent, currentBranch: current, defaultBranch: def,
                        worktreeCount: wt.entries.count, requestedPath: path)
    }

    public func listBranches(repoPath: String) async throws -> [String] {
        let info = try await inspectRepo(at: repoPath)
        let o = try await must(info.path, ["for-each-ref", "--sort=-committerdate", "--format=%(refname:short)", "refs/heads"])
        let all = o.split(separator: "\n").map(String.init)
        guard let d = info.defaultBranch, all.contains(d) else { return all }
        return [d] + all.filter { $0 != d }
    }

    public func preflight(_ r: WorktreeRequest) async -> [GitWorktreeError] {
        do { return try await runPreflight(r) } catch let e as GitWorktreeError { return [e] } catch { return [.gitFailed(stderr: "\(error)")] }
    }

    private func runPreflight(_ r: WorktreeRequest) async throws -> [GitWorktreeError] {
        let info: RepoInfo
        do { info = try await inspectRepo(at: r.repoPath) } catch let e as GitWorktreeError { return [e] }
        guard let def = info.defaultBranch else { return [.emptyRepo] }
        var out: [GitWorktreeError] = []
        // The path is free text from the UI: it must be absolute and free of ".." so git and FileManager agree on it, and can never be read as an option.
        let comps = r.worktreePath.split(separator: "/", omittingEmptySubsequences: true)
        if !r.worktreePath.hasPrefix("/") || comps.contains("..") { return [.pathNotWritable(r.worktreePath)] }
        let validName = try await git(info.path, ["check-ref-format", "--branch", r.branch]).ok && !r.branch.hasPrefix("-")
        if !validName { out.append(.invalidBranchName(r.branch)) }
        let base = r.baseBranch ?? def
        var baseOK = false
        if !base.hasPrefix("-") { baseOK = try await git(info.path, ["rev-parse", "--verify", "--quiet", "\(base)^{commit}"]).ok }
        if !baseOK { out.append(.baseBranchMissing(base)) }
        if validName {
            if try await branchExists(info.path, r.branch) { out.append(.branchExists(r.branch)) }
            if let at = try await worktrees(info.path).entries.first(where: { $0.branch == r.branch }) {
                out.append(.branchCheckedOut(branch: r.branch, path: at.path))
            }
        }
        if Self.isMain(r.worktreePath, info) { out.append(.mainWorktree(path: r.worktreePath)) }
        else if FileManager.default.fileExists(atPath: r.worktreePath) { out.append(.pathExists(r.worktreePath)) }
        else {
            let parent = URL(fileURLWithPath: r.worktreePath).deletingLastPathComponent().path
            if !isDir(parent) || !FileManager.default.isWritableFile(atPath: parent) { out.append(.pathNotWritable(parent)) }
        }
        return out
    }

    public func createWorktree(_ r: WorktreeRequest) async throws -> WorktreeInfo {
        let info = try await inspectRepo(at: r.repoPath)
        if Self.isMain(r.worktreePath, info) { throw GitWorktreeError.mainWorktree(path: r.worktreePath) }
        if let first = await preflight(r).first { throw first }
        let base = r.baseBranch ?? info.defaultBranch ?? ""
        try await must(info.path, ["worktree", "add", "-b", r.branch, "--", r.worktreePath, base])
        return WorktreeInfo(branch: r.branch, path: r.worktreePath, baseBranch: base)
    }

    public func status(repoPath: String, branch: String?, worktreePath: String?) async -> WorktreeStatus {
        do { return try await readStatus(repoPath: repoPath, branch: branch, worktreePath: worktreePath) }
        catch GitWorktreeError.repoMissing { return WorktreeStatus(health: .repoMissing) }
        catch { return WorktreeStatus(health: .notAGitRepo) }
    }

    private func readStatus(repoPath: String, branch: String?, worktreePath: String?) async throws -> WorktreeStatus {
        let info = try await inspectRepo(at: repoPath)
        guard let wt = worktreePath else { return WorktreeStatus(health: .ok, branch: branch ?? info.currentBranch) }
        let live = isDir(wt) ? try await git(wt, ["rev-parse", "--is-inside-work-tree"]).ok : false
        guard live else {
            var have = true
            if let branch { have = try await branchExists(info.path, branch) }
            return WorktreeStatus(health: have ? .worktreeMissing : .branchMissing, branch: branch)
        }
        let head = try await git(wt, ["symbolic-ref", "--short", "-q", "HEAD"])
        let dirty = try await git(wt, ["status", "--porcelain"]).text.isEmpty == false
        var upstream = try await git(wt, ["rev-list", "--left-right", "--count", "HEAD...@{upstream}"])
        if !upstream.ok, let d = info.defaultBranch { upstream = try await git(wt, ["rev-list", "--left-right", "--count", "HEAD...\(d)"]) }
        let counts = upstream.ok ? upstream.text.split(whereSeparator: \.isWhitespace).compactMap { Int($0) } : []
        return WorktreeStatus(health: .ok, branch: head.ok && !head.text.isEmpty ? head.text : nil, isDirty: dirty,
                              ahead: counts.count == 2 ? counts[0] : nil, behind: counts.count == 2 ? counts[1] : nil)
    }

    public func restoreWorktree(repoPath: String, branch: String, worktreePath: String) async throws {
        let info = try await inspectRepo(at: repoPath)
        if Self.isMain(worktreePath, info) { throw GitWorktreeError.mainWorktree(path: worktreePath) }
        try await must(info.path, ["worktree", "prune"])   // drops admin entries of missing folders only
        guard try await branchExists(info.path, branch) else { throw GitWorktreeError.branchMissing(branch) }
        if let at = try await worktrees(info.path).entries.first(where: { $0.branch == branch }) {
            throw GitWorktreeError.branchCheckedOut(branch: branch, path: at.path)
        }
        if FileManager.default.fileExists(atPath: worktreePath) { throw GitWorktreeError.pathExists(worktreePath) }
        try await must(info.path, ["worktree", "add", "--", worktreePath, branch])
    }

    /// Explicit, confirmed, archived-only UI action. Never forced; branch via `-d`.
    public func removeWorktree(repoPath: String, worktreePath: String, deleteBranch: Bool) async throws {
        let info = try await inspectRepo(at: repoPath)
        if Self.isMain(worktreePath, info) { throw GitWorktreeError.mainWorktree(path: worktreePath) }
        guard isDir(worktreePath) else { throw GitWorktreeError.worktreeMissing(path: worktreePath) }
        let branch = try await git(worktreePath, ["symbolic-ref", "--short", "-q", "HEAD"]).text
        if try await !git(worktreePath, ["status", "--porcelain"]).text.isEmpty { throw GitWorktreeError.dirtyTree(path: worktreePath) }
        try await must(info.path, ["worktree", "remove", "--", worktreePath])
        if deleteBranch, !branch.isEmpty { try await must(info.path, ["branch", "-d", branch]) }
    }
}
