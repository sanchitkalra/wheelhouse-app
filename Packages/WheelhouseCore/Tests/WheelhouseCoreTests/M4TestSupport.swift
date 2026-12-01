import Foundation
import Testing
@testable import WheelhouseCore

// Shared helpers for the M4 contract tests (docs/contracts/m4.md). Temp dirs only; never a user repo or global git config.

enum M4Env {
    /// Process-wide, once: global/system git config disabled, HOME and author identity pointed at throwaway values.
    static let isolated: Void = {
        let home = NSTemporaryDirectory() + "wheelhouse-m4-home-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        setenv("HOME", home, 1)
        setenv("GIT_CONFIG_GLOBAL", "/dev/null", 1)
        setenv("GIT_CONFIG_NOSYSTEM", "1", 1)
        setenv("GIT_AUTHOR_NAME", "Wheelhouse Test", 1); setenv("GIT_AUTHOR_EMAIL", "test@wheelhouse.invalid", 1)
        setenv("GIT_COMMITTER_NAME", "Wheelhouse Test", 1); setenv("GIT_COMMITTER_EMAIL", "test@wheelhouse.invalid", 1)
    }()
}

func realPath(_ p: String) -> String {
    guard let r = realpath(p, nil) else { return p }
    defer { free(r) }
    return String(cString: r)
}

@discardableResult
func runGit(_ args: [String], in dir: String, env: [String: String] = [:]) -> (code: Int32, out: String, err: String) {
    _ = M4Env.isolated
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    p.arguments = ["-C", dir] + args
    var e = ProcessInfo.processInfo.environment
    for (k, v) in env { e[k] = v }
    p.environment = e
    let o = Pipe(), er = Pipe()
    p.standardOutput = o; p.standardError = er
    do { try p.run() } catch { return (-1, "", "\(error)") }
    let out = o.fileHandleForReading.readDataToEndOfFile(), err = er.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
            String(decoding: err, as: UTF8.self))
}

/// Throwaway repo at `<root>/repo`; siblings (worktrees, remotes) live in `<root>`. Teardown removes `root`.
final class TempRepo: @unchecked Sendable {
    let root: String, path: String
    init(commits: Int, branch: String) {
        _ = M4Env.isolated
        root = realPath(FileManager.default.temporaryDirectory.path) + "/wheelhouse-m4-\(UUID().uuidString)"
        path = root + "/repo"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        runGit(["init", "-q", "-b", branch], in: path)
        runGit(["config", "user.name", "Wheelhouse Test"], in: path)
        runGit(["config", "user.email", "test@wheelhouse.invalid"], in: path)
        runGit(["config", "commit.gpgsign", "false"], in: path)
        for i in 0..<commits { commit("file\(i + 1).txt", "content \(i + 1)\n", "commit \(i + 1)") }
    }
    deinit { try? FileManager.default.removeItem(atPath: root) }
    static func make(commits: Int = 1, branch: String = "main") -> TempRepo { TempRepo(commits: commits, branch: branch) }

    func sibling(_ name: String) -> String { root + "/" + name }
    @discardableResult func git(_ args: String..., in dir: String? = nil) -> String { runGit(args, in: dir ?? path).out }
    func commit(_ file: String, _ content: String, _ msg: String, date: String? = nil, in dir: String? = nil) {
        let d = dir ?? path
        try? content.write(toFile: d + "/" + file, atomically: true, encoding: .utf8)
        var env: [String: String] = [:]
        if let date { env["GIT_AUTHOR_DATE"] = date; env["GIT_COMMITTER_DATE"] = date }
        runGit(["add", "-A"], in: d)
        runGit(["commit", "-q", "-m", msg], in: d, env: env)
    }
    func branchExists(_ b: String, in dir: String? = nil) -> Bool { runGit(["rev-parse", "--verify", "-q", "refs/heads/\(b)"], in: dir ?? path).code == 0 }
    func rev(_ ref: String, in dir: String? = nil) -> String { git("rev-parse", ref, in: dir) }
    /// Bare remote at `<root>/remote.git` with `origin` added to the repo (nothing pushed yet).
    @discardableResult func addBareRemote() -> String {
        let r = sibling("remote.git")
        try? FileManager.default.createDirectory(atPath: r, withIntermediateDirectories: true)
        runGit(["init", "-q", "--bare", "-b", "main"], in: r)
        git("remote", "add", "origin", r)
        return r
    }
}

func req(_ r: TempRepo, _ branch: String, folder: String? = nil, base: String? = nil) -> WorktreeRequest {
    WorktreeRequest(repoPath: r.path, branch: branch, worktreePath: r.sibling(folder ?? "repo-\(branch)"), baseBranch: base)
}

func gitError<T>(_ f: () async throws -> T) async -> GitWorktreeError? {
    do { _ = try await f() } catch { return error as? GitWorktreeError }
    return nil
}
func anyError(_ f: () throws -> Void) -> Error? { do { try f() } catch { return error }; return nil }
func anyErrorAsync(_ f: () async throws -> Void) async -> Error? { do { try await f() } catch { return error }; return nil }

// MARK: store fixtures (in-memory DB)

let T0 = 1_700_000_000
func memStore() throws -> WheelhouseStore { try WheelhouseStore(path: nil) }
func addRepoRow(_ s: WheelhouseStore, _ id: String, _ name: String? = nil, path: String? = nil) throws {
    try s.insert(Repo(id: id, name: name ?? id, path: path ?? "/code/\(id)", createdAt: T0))
}
func addProjectRow(_ s: WheelhouseStore, _ id: String, repo: String = "r1", status: ProjectStatus = .live, active: Int = T0,
                   branch: String? = nil, worktree: String? = nil, name: String? = nil) throws {
    try s.insert(Project(id: id, repoId: repo, name: name ?? id, branch: branch, worktreePath: worktree, status: status, createdAt: T0, lastActiveAt: active))
}
func addSession(_ s: WheelhouseStore, _ id: String, _ project: String = "p1", start: Int, end: Int? = nil, last: Int? = nil,
                parent: String? = nil, state: SessionState = .idle, reason: String? = nil) throws {
    try s.insert(Session(id: id, projectId: project, title: id, cwd: "/tmp", state: state, stateReason: reason,
                         parentSessionId: parent, startedAt: start, endedAt: end, lastEventAt: last))
}
/// r1 + p1 ready.
func baseStore() throws -> WheelhouseStore {
    let s = try memStore(); try addRepoRow(s, "r1"); try addProjectRow(s, "p1"); return s
}
func utcCalendar() -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
func istCalendar() -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 19_800)!; return c }
