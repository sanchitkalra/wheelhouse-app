import Foundation
import Testing
@testable import WheelhouseCore

// docs/contracts/m4.md section 1 (create, preflight, inspect, branches). Real git, temp repos only.

@Suite struct GitWorktreeContractTests {
    let git = ProcessGitWorktree()

    // MARK: create

    @Test func createWorktreeMakesBranchAndFolder() async throws {
        let r = TempRepo.make(commits: 2)
        let q = req(r, "feat")
        let info = try await git.createWorktree(q)
        #expect(info.branch == "feat" && info.path == q.worktreePath && info.baseBranch == "main")
        #expect(r.branchExists("feat"))
        #expect(r.rev("feat") == r.rev("main"))
        #expect(FileManager.default.fileExists(atPath: q.worktreePath + "/file2.txt"))
        #expect(r.git("worktree", "list", "--porcelain").contains("worktree " + realPath(q.worktreePath)))
        #expect(r.git("rev-parse", "--abbrev-ref", "HEAD", in: q.worktreePath) == "feat")
    }

    @Test func createWorktreeFromNonDefaultBase() async throws {
        let r = TempRepo.make(commits: 1)
        r.git("checkout", "-q", "-b", "dev"); r.commit("dev.txt", "d", "dev commit"); r.git("checkout", "-q", "main")
        let info = try await git.createWorktree(req(r, "feat", base: "dev"))
        #expect(info.baseBranch == "dev")
        #expect(r.rev("feat") == r.rev("dev") && r.rev("feat") != r.rev("main"))
    }

    @Test func createWorktreeThrowsFirstPreflightErrorAndChangesNothing() async throws {
        let r = TempRepo.make()
        let q = req(r, "feat", base: "nope")
        try FileManager.default.createDirectory(atPath: q.worktreePath, withIntermediateDirectories: true)
        let before = r.git("for-each-ref")
        let e = await gitError { try await git.createWorktree(q) }
        #expect(e == .baseBranchMissing("nope"))     // base precedes path in the contract order
        #expect(!r.branchExists("feat"))
        #expect(r.git("for-each-ref") == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: q.worktreePath).isEmpty)
        #expect(r.git("worktree", "list", "--porcelain").components(separatedBy: "worktree ").count == 2)
    }

    @Test func createWorktreeOnEmptyRepoThrowsEmptyRepo() async {
        let r = TempRepo.make(commits: 0)
        let q = req(r, "feat")
        let e = await gitError { try await git.createWorktree(q) }
        #expect(e == .emptyRepo)
        #expect(!FileManager.default.fileExists(atPath: q.worktreePath))
    }

    // MARK: preflight

    @Test func preflightIsEmptyWhenSafe() async {
        let r = TempRepo.make()
        #expect(await git.preflight(req(r, "feat")) == [])
    }

    @Test func preflightReportsBranchExists() async {
        let r = TempRepo.make(); r.git("branch", "feat")
        #expect(await git.preflight(req(r, "feat")) == [.branchExists("feat")])
    }

    @Test func preflightReportsPathExistsEvenIfEmptyDir() async throws {
        let r = TempRepo.make()
        let q = req(r, "feat")
        try FileManager.default.createDirectory(atPath: q.worktreePath, withIntermediateDirectories: true)
        #expect(await git.preflight(q) == [.pathExists(q.worktreePath)])
    }

    @Test func preflightReportsPathExistsForPlainFile() async {
        let r = TempRepo.make()
        let q = req(r, "feat")
        FileManager.default.createFile(atPath: q.worktreePath, contents: Data("x".utf8))
        #expect(await git.preflight(q) == [.pathExists(q.worktreePath)])
    }

    @Test func preflightReportsInvalidBranchName() async {
        let r = TempRepo.make()
        for bad in ["bad..name", "has space", "end.lock", "-leading", "a~b"] {
            let errs = await git.preflight(req(r, bad, folder: "wt-x"))
            #expect(errs.contains(.invalidBranchName(bad)), "\(bad) -> \(errs)")
        }
    }

    @Test func preflightReportsBaseMissing() async {
        let r = TempRepo.make()
        #expect(await git.preflight(req(r, "feat", base: "nope")) == [.baseBranchMissing("nope")])
    }

    @Test func preflightReportsBranchCheckedOutElsewhere() async throws {
        let r = TempRepo.make()
        let other = r.sibling("elsewhere")
        r.git("worktree", "add", "-q", "-b", "feat", other)
        let errs = await git.preflight(req(r, "feat"))
        #expect(errs.contains(.branchExists("feat")))
        let co = errs.compactMap { e -> (String, String)? in if case let .branchCheckedOut(b, p) = e { (b, p) } else { nil } }
        #expect(co.count == 1 && co[0].0 == "feat" && realPath(co[0].1) == realPath(other))
        // contract order: branchExists before branchCheckedOut
        let i = try #require(errs.firstIndex(of: .branchExists("feat")))
        let j = try #require(errs.firstIndex { if case .branchCheckedOut = $0 { true } else { false } })
        #expect(i < j)
    }

    @Test func preflightReturnsAllConflictsAtOnce() async throws {
        let r = TempRepo.make(); r.git("branch", "feat")
        let q = req(r, "feat", base: "nope")
        try FileManager.default.createDirectory(atPath: q.worktreePath, withIntermediateDirectories: true)
        #expect(await git.preflight(q) == [.baseBranchMissing("nope"), .branchExists("feat"), .pathExists(q.worktreePath)])
    }

    @Test func preflightRepoErrorsComeFirst() async throws {
        let r = TempRepo.make()
        let missing = await git.preflight(WorktreeRequest(repoPath: r.sibling("gone"), branch: "x", worktreePath: r.sibling("w"), baseBranch: nil))
        #expect(missing.first == .repoMissing(path: r.sibling("gone")))
        let plain = r.sibling("plain"); try FileManager.default.createDirectory(atPath: plain, withIntermediateDirectories: true)
        let nr = await git.preflight(WorktreeRequest(repoPath: plain, branch: "x", worktreePath: r.sibling("w"), baseBranch: nil))
        #expect(nr.first == .notAGitRepo(path: plain))
    }

    @Test func preflightReportsPathNotWritableWhenParentMissing() async {
        let r = TempRepo.make()
        let q = WorktreeRequest(repoPath: r.path, branch: "feat", worktreePath: r.sibling("no/such/parent/wt"), baseBranch: nil)
        let errs = await git.preflight(q)
        #expect(errs.contains { if case .pathNotWritable = $0 { true } else { false } }, "\(errs)")
    }

    @Test func preflightHasNoSideEffects() async throws {
        let r = TempRepo.make(commits: 2); r.git("branch", "taken")
        try "dirty".write(toFile: r.path + "/untracked.txt", atomically: true, encoding: .utf8)
        func snap() -> [String] {
            [r.git("for-each-ref"), r.git("status", "--porcelain"), r.git("worktree", "list", "--porcelain"),
             ((try? FileManager.default.contentsOfDirectory(atPath: r.root)) ?? []).sorted().joined(separator: ","),
             r.git("rev-parse", "HEAD")]
        }
        let before = snap()
        _ = await git.preflight(req(r, "fresh"))
        _ = await git.preflight(req(r, "taken", base: "nope"))
        _ = await git.preflight(req(r, "bad..name"))
        #expect(snap() == before)
    }

    // MARK: inspectRepo

    @Test func inspectRepoOnNonRepoThrowsNotAGitRepo() async throws {
        let r = TempRepo.make()
        let plain = r.sibling("plain"); try FileManager.default.createDirectory(atPath: plain, withIntermediateDirectories: true)
        let e = await gitError { try await git.inspectRepo(at: plain) }
        #expect(e == .notAGitRepo(path: plain))
    }

    @Test func inspectRepoOnMissingFolderThrowsRepoMissing() async {
        let r = TempRepo.make()
        let gone = r.sibling("gone")
        let e = await gitError { try await git.inspectRepo(at: gone) }
        #expect(e == .repoMissing(path: gone))
    }

    @Test func inspectRepoOnBareRepoThrowsNotAGitRepo() async throws {
        let r = TempRepo.make()
        let bare = r.sibling("bare.git"); try FileManager.default.createDirectory(atPath: bare, withIntermediateDirectories: true)
        runGit(["init", "-q", "--bare"], in: bare)
        let e = await gitError { try await git.inspectRepo(at: bare) }
        #expect(e == .notAGitRepo(path: bare))
    }

    @Test func inspectRepoReturnsRootNameAndBranches() async throws {
        let r = TempRepo.make()
        let info = try await git.inspectRepo(at: r.path)
        #expect(info.path == r.path && info.name == "repo")
        #expect(info.currentBranch == "main" && info.defaultBranch == "main")
    }

    @Test func inspectRepoDetachedHeadHasNilCurrentBranch() async throws {
        let r = TempRepo.make(commits: 2)
        r.git("checkout", "-q", "--detach", "HEAD~1")
        #expect(try await git.inspectRepo(at: r.path).currentBranch == nil)
    }

    @Test func inspectRepoFromSubfolderReturnsRoot() async throws {
        let r = TempRepo.make()
        let sub = r.path + "/a/b"; try FileManager.default.createDirectory(atPath: sub, withIntermediateDirectories: true)
        #expect(try await git.inspectRepo(at: sub).path == r.path)
    }

    @Test func inspectRepoFromLinkedWorktreeReturnsMainRoot() async throws {
        let r = TempRepo.make()
        let info = try await git.createWorktree(req(r, "feat"))
        let got = try await git.inspectRepo(at: info.path)
        #expect(got.path == r.path && got.name == "repo")
    }

    @Test func inspectRepoResolvesSymlinkedPath() async throws {
        let r = TempRepo.make()
        let link = r.sibling("link")
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: r.path)
        #expect(try await git.inspectRepo(at: link).path == r.path)
    }

    // MARK: default branch, listBranches

    @Test func defaultBranchPrefersOriginHeadThenMainThenMasterThenCurrent() async throws {
        // current only
        let t = TempRepo.make(branch: "trunk")
        #expect(try await git.inspectRepo(at: t.path).defaultBranch == "trunk")
        // master beats current
        let m = TempRepo.make(branch: "master")
        m.git("checkout", "-q", "-b", "topic")
        #expect(try await git.inspectRepo(at: m.path).defaultBranch == "master")
        // main beats master
        m.git("branch", "main")
        #expect(try await git.inspectRepo(at: m.path).defaultBranch == "main")
        // origin/HEAD beats main
        m.git("branch", "develop")
        let remote = m.addBareRemote()
        m.git("push", "-q", "origin", "main", "develop")
        m.git("remote", "set-head", "origin", "develop")
        _ = remote
        #expect(try await git.inspectRepo(at: m.path).defaultBranch == "develop")
    }

    @Test func emptyRepoHasNilDefaultBranch() async throws {
        let r = TempRepo.make(commits: 0)
        #expect(try await git.inspectRepo(at: r.path).defaultBranch == nil)
    }

    @Test func listBranchesPutsDefaultFirst() async throws {
        let r = TempRepo.make(commits: 0)
        r.commit("a.txt", "1", "main", date: "2020-01-01T00:00:00Z")
        r.git("checkout", "-q", "-b", "older"); r.commit("b.txt", "2", "older", date: "2021-01-01T00:00:00Z")
        r.git("checkout", "-q", "-b", "newer"); r.commit("c.txt", "3", "newer", date: "2022-01-01T00:00:00Z")
        r.git("checkout", "-q", "older")
        #expect(try await git.listBranches(repoPath: r.path) == ["main", "newer", "older"])
    }
}
