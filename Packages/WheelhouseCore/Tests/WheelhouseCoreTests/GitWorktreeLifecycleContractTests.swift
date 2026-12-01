import Foundation
import Testing
@testable import WheelhouseCore

// docs/contracts/m4.md section 1: status, restore, remove, failure mapping. Real git, temp repos only.

@Suite struct GitWorktreeLifecycleContractTests {
    let git = ProcessGitWorktree()
    let fm = FileManager.default

    // MARK: status

    @Test func statusReportsOkDirtyAheadBehind() async throws {
        let r = TempRepo.make()
        r.addBareRemote(); r.git("push", "-q", "-u", "origin", "main")
        var s = await git.status(repoPath: r.path, branch: "main", worktreePath: r.path)
        #expect(s.health == .ok && s.branch == "main" && !s.isDirty && s.ahead == 0 && s.behind == 0)
        // dirty
        try "x".write(toFile: r.path + "/untracked.txt", atomically: true, encoding: .utf8)
        s = await git.status(repoPath: r.path, branch: "main", worktreePath: r.path)
        #expect(s.isDirty)
        try fm.removeItem(atPath: r.path + "/untracked.txt")
        // ahead 1
        r.commit("l.txt", "l", "local")
        s = await git.status(repoPath: r.path, branch: "main", worktreePath: r.path)
        #expect(s.ahead == 1 && s.behind == 0)
        // behind 1 (and still ahead 1) after another clone pushes
        let other = r.sibling("clone")
        runGit(["clone", "-q", r.sibling("remote.git"), other], in: r.root)
        r.commit("o.txt", "o", "other", in: other)
        runGit(["push", "-q", "origin", "main"], in: other)
        r.git("fetch", "-q", "origin")
        s = await git.status(repoPath: r.path, branch: "main", worktreePath: r.path)
        #expect(s.ahead == 1 && s.behind == 1)
    }

    @Test func statusWithoutUpstreamComparesToDefaultBranch() async throws {
        let r = TempRepo.make()
        let info = try await git.createWorktree(req(r, "feat"))
        r.commit("f.txt", "f", "on feat", in: info.path)
        let s = await git.status(repoPath: r.path, branch: "feat", worktreePath: info.path)
        #expect(s.health == .ok && s.branch == "feat" && s.ahead == 1 && s.behind == 0)
    }

    @Test func statusOkWithoutWorktreePathWhenRepoFine() async {
        let r = TempRepo.make()
        let s = await git.status(repoPath: r.path, branch: nil, worktreePath: nil)
        #expect(s.health == .ok)
    }

    @Test func statusWorktreeMissingWhenFolderDeleted() async throws {
        let r = TempRepo.make()
        let info = try await git.createWorktree(req(r, "feat"))
        try fm.removeItem(atPath: info.path)
        let s = await git.status(repoPath: r.path, branch: "feat", worktreePath: info.path)
        #expect(s.health == .worktreeMissing && !s.isDirty)
    }

    @Test func statusBranchMissingWhenFolderAndBranchGone() async throws {
        let r = TempRepo.make()
        let info = try await git.createWorktree(req(r, "feat"))
        try fm.removeItem(atPath: info.path)
        r.git("worktree", "prune"); r.git("branch", "-D", "feat")
        let s = await git.status(repoPath: r.path, branch: "feat", worktreePath: info.path)
        #expect(s.health == .branchMissing && !s.isDirty)
    }

    @Test func statusRepoMissing() async {
        let r = TempRepo.make()
        let s = await git.status(repoPath: r.sibling("gone"), branch: "feat", worktreePath: r.sibling("gone-feat"))
        #expect(s.health == .repoMissing && !s.isDirty)
    }

    @Test func statusNotAGitRepo() async throws {
        let r = TempRepo.make()
        let plain = r.sibling("plain"); try fm.createDirectory(atPath: plain, withIntermediateDirectories: true)
        let s = await git.status(repoPath: plain, branch: nil, worktreePath: nil)
        #expect(s.health == .notAGitRepo)
    }

    @Test func statusNeverThrows() async {
        // non-throwing by signature; garbage and a broken git binary must still yield a non-ok health, not a crash or hang
        let junk = await git.status(repoPath: "", branch: "", worktreePath: "")
        #expect(junk.health != .ok)
        let broken = await ProcessGitWorktree(gitPath: "/nonexistent/git").status(repoPath: "/tmp", branch: nil, worktreePath: nil)
        _ = broken   // any value is fine; returning at all (no throw/crash/hang) is the assertion
    }

    // MARK: restore

    @Test func restoreWorktreeRecreatesFolderAfterManualDelete() async throws {
        let r = TempRepo.make()
        let info = try await git.createWorktree(req(r, "feat"))
        try fm.removeItem(atPath: info.path)          // stale registration remains until pruned
        try await git.restoreWorktree(repoPath: r.path, branch: "feat", worktreePath: info.path)
        #expect(fm.fileExists(atPath: info.path + "/file1.txt"))
        #expect(r.git("rev-parse", "--abbrev-ref", "HEAD", in: info.path) == "feat")
        let s = await git.status(repoPath: r.path, branch: "feat", worktreePath: info.path)
        #expect(s.health == .ok)
    }

    @Test func restoreWorktreeMissingBranchThrowsBranchMissing() async {
        let r = TempRepo.make()
        let p = r.sibling("repo-gone")
        let e = await gitError { try await git.restoreWorktree(repoPath: r.path, branch: "gone", worktreePath: p) }
        #expect(e == .branchMissing("gone"))
        #expect(!fm.fileExists(atPath: p))
    }

    @Test func restoreNeverForcesOverBranchLiveElsewhere() async throws {
        let r = TempRepo.make()
        let live = try await git.createWorktree(req(r, "feat"))
        let second = r.sibling("repo-feat-again")
        let e = await gitError { try await git.restoreWorktree(repoPath: r.path, branch: "feat", worktreePath: second) }
        #expect(e != nil)
        #expect(!fm.fileExists(atPath: second))
        #expect(fm.fileExists(atPath: live.path))
    }

    // MARK: remove

    @Test func removeWorktreeRefusesDirtyTree() async throws {
        let r = TempRepo.make()
        let info = try await git.createWorktree(req(r, "feat"))
        try "wip".write(toFile: info.path + "/wip.txt", atomically: true, encoding: .utf8)
        for del in [false, true] {
            let e = await gitError { try await git.removeWorktree(repoPath: r.path, worktreePath: info.path, deleteBranch: del) }
            if case .dirtyTree(let p)? = e { #expect(realPath(p) == realPath(info.path)) } else { Issue.record("expected dirtyTree, got \(String(describing: e))") }
            #expect(fm.fileExists(atPath: info.path + "/wip.txt") && r.branchExists("feat"))
        }
    }

    @Test func removeWorktreeRefusesModifiedTrackedFile() async throws {
        let r = TempRepo.make()
        let info = try await git.createWorktree(req(r, "feat"))
        try "changed".write(toFile: info.path + "/file1.txt", atomically: true, encoding: .utf8)
        let e = await gitError { try await git.removeWorktree(repoPath: r.path, worktreePath: info.path, deleteBranch: false) }
        if case .dirtyTree? = e {} else { Issue.record("expected dirtyTree, got \(String(describing: e))") }
        #expect(fm.fileExists(atPath: info.path))
    }

    @Test func removeWorktreeKeepsBranchUnlessAsked() async throws {
        let r = TempRepo.make()
        let keep = try await git.createWorktree(req(r, "keep"))
        try await git.removeWorktree(repoPath: r.path, worktreePath: keep.path, deleteBranch: false)
        #expect(!fm.fileExists(atPath: keep.path) && r.branchExists("keep"))
        let drop = try await git.createWorktree(req(r, "drop"))
        try await git.removeWorktree(repoPath: r.path, worktreePath: drop.path, deleteBranch: true)
        #expect(!fm.fileExists(atPath: drop.path) && !r.branchExists("drop"))
    }

    @Test func removeWorktreeNeverForces() async throws {
        let r = TempRepo.make()
        let info = try await git.createWorktree(req(r, "feat"))
        r.commit("unmerged.txt", "u", "unmerged work", in: info.path)       // clean tree, but branch unmerged: `-d` must refuse
        let e = await gitError { try await git.removeWorktree(repoPath: r.path, worktreePath: info.path, deleteBranch: true) }
        if case .gitFailed? = e {} else { Issue.record("expected gitFailed, got \(String(describing: e))") }
        #expect(r.branchExists("feat"))                                     // commits not lost
        #expect(r.git("log", "--oneline", "feat").contains("unmerged work"))
    }

    // MARK: failure mapping

    private func script(_ r: TempRepo, _ body: String) throws -> String {
        let p = r.sibling("fakegit.sh")
        try ("#!/bin/sh\n" + body + "\n").write(toFile: p, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: p)
        return p
    }

    /// Real git for everything except listing refs, which fails with the given shell body.
    private func failingListGit(_ r: TempRepo, _ body: String) throws -> ProcessGitWorktree {
        ProcessGitWorktree(gitPath: try script(r, "case \"$*\" in *for-each-ref*|*' branch'*|*--list*) \(body);; *) exec /usr/bin/git \"$@\";; esac"))
    }

    @Test func gitFailedCarriesStderr() async throws {
        let r = TempRepo.make()
        let fake = try failingListGit(r, "echo 'fatal: boom' >&2; echo 'second line' >&2; exit 1")
        let e = await gitError { try await fake.listBranches(repoPath: r.path) }
        guard case .gitFailed(let stderr)? = e else { Issue.record("expected gitFailed, got \(String(describing: e))"); return }
        #expect(stderr.contains("fatal: boom") && stderr.contains("second line"))
        #expect(e?.message == "Git failed: fatal: boom")
    }

    @Test func gitFailedStderrIsCappedAt2000Chars() async throws {
        let r = TempRepo.make()
        let fake = try failingListGit(r, "head -c 6000 /dev/zero | tr '\\0' 'x' >&2; exit 1")
        let e = await gitError { try await fake.listBranches(repoPath: r.path) }
        guard case .gitFailed(let stderr)? = e else { Issue.record("expected gitFailed, got \(String(describing: e))"); return }
        #expect(stderr.count <= 2000 && stderr.count > 1000)
    }

    /// Contract: gitFailed = "anything else, raw stderr". A git that fails every call with unrecognised stderr must not be reported as notAGitRepo.
    @Test func unrecognisedGitFailureOnInspectIsGitFailedNotNotAGitRepo() async throws {
        let r = TempRepo.make()
        let fake = ProcessGitWorktree(gitPath: try script(r, "echo 'fatal: boom' >&2\nexit 1"))
        let e = await gitError { try await fake.inspectRepo(at: r.path) }
        guard case .gitFailed(let stderr)? = e else { Issue.record("expected gitFailed, got \(String(describing: e))"); return }
        #expect(stderr.contains("boom"))
    }

    @Test func missingGitBinaryThrowsGitNotFound() async {
        let r = TempRepo.make()
        let e = await gitError { try await ProcessGitWorktree(gitPath: "/nonexistent/git").inspectRepo(at: r.path) }
        #expect(e == .gitNotFound)
    }
}
