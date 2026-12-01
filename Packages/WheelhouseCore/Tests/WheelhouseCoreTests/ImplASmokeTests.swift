import Foundation
import Testing
@testable import WheelhouseCore

@Suite struct ImplASmokeTests {
    func sh(_ dir: String, _ a: [String]) throws {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir, "-c", "user.name=t", "-c", "user.email=t@t"] + a
        p.environment = ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null", "HOME": dir]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
    }

    @Test func gitLifecycleOnTempRepo() async throws {
        setenv("GIT_CONFIG_GLOBAL", "/dev/null", 1); setenv("GIT_CONFIG_SYSTEM", "/dev/null", 1)
        let tmp = Self.realTmp().appendingPathComponent("ia-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let repo = tmp.appendingPathComponent("repo").path
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        try sh(repo, ["init", "-b", "main"])
        let g = ProcessGitWorktree()
        await #expect(throws: GitWorktreeError.emptyRepo) { _ = try await g.createWorktree(.init(repoPath: repo, branch: "x", worktreePath: tmp.path + "/w")) }
        try sh(repo, ["commit", "--allow-empty", "-m", "i"])
        let info = try await g.inspectRepo(at: repo)
        #expect(info.path == repo && info.defaultBranch == "main" && info.currentBranch == "main")
        let wt = tmp.appendingPathComponent("repo-feat").path
        let req = WorktreeRequest(repoPath: repo, branch: "feat", worktreePath: wt)
        #expect(await g.preflight(req).isEmpty)
        _ = try await g.createWorktree(req)
        #expect(await g.preflight(req) == [.branchExists("feat"), .branchCheckedOut(branch: "feat", path: wt), .pathExists(wt)])
        #expect(try await g.inspectRepo(at: wt).path == repo)
        #expect(await g.status(repoPath: repo, branch: "feat", worktreePath: wt).health == .ok)
        try FileManager.default.removeItem(atPath: wt)
        #expect(await g.status(repoPath: repo, branch: "feat", worktreePath: wt).health == .worktreeMissing)
        try await g.restoreWorktree(repoPath: repo, branch: "feat", worktreePath: wt)
        FileManager.default.createFile(atPath: wt + "/f", contents: Data("x".utf8))
        await #expect(throws: GitWorktreeError.dirtyTree(path: wt)) { try await g.removeWorktree(repoPath: repo, worktreePath: wt, deleteBranch: true) }
        try FileManager.default.removeItem(atPath: wt + "/f")
        try await g.removeWorktree(repoPath: repo, worktreePath: wt, deleteBranch: true)
        #expect(await g.status(repoPath: repo, branch: "feat", worktreePath: wt).health == .branchMissing)
    }

    @Test func storeAndNaming() throws {
        #expect(WorktreeNaming.slug("Bio-KYC retry flow") == "bio-kyc-retry-flow")
        #expect(GitWorktreeError.branchExists("a-2").suggestion == "a-3")
        let s = try WheelhouseStore(path: nil)
        let r = try s.addRepo(path: "/x/r", name: nil, now: 1)
        let p = try s.createProject(repoId: r.id, name: " P ", branch: nil, worktreePath: nil, id: "p", now: 1)
        try s.archiveProject(id: p.id, now: 2)
        #expect(try s.sidebarSnapshot(now: 3).groups.first?.archivedCount == 1)
    }

    static func realTmp() -> URL { URL(fileURLWithPath: ProcessGitWorktree.realpath(NSTemporaryDirectory())) }
}
