import Foundation
import Testing
import GRDB
@testable import WheelhouseCore

// docs/contracts/mt.md section 2 and T3/T11: the main checkout is never removed, replaced or archived; every layer refuses.

@Suite struct ThrowawaySafetyTests {
    /// Real temp repo with a store row pointing at it and a throwaway ensured through the service.
    struct Rig { let repo: TempRepo, store: WheelhouseStore, svc: ProjectService, git: any GitWorktree, project: Project }
    func rig(git: (any GitWorktree)? = nil) async throws -> Rig {
        let repo = TempRepo.make(commits: 2)
        let g = git ?? ProcessGitWorktree()
        let store = try memStore()
        try store.insert(Repo(id: "r1", name: "repo", path: repo.path, createdAt: T0))
        let svc = ProjectService(store: store, git: g, now: { T0 + 1 })
        return Rig(repo: repo, store: store, svc: svc, git: g, project: try await svc.ensureThrowaway(repoId: "r1"))
    }
    func intact(_ r: Rig, file: String = "file1.txt") {
        #expect(FileManager.default.fileExists(atPath: r.repo.path + "/.git") && FileManager.default.fileExists(atPath: r.repo.path + "/" + file))
        #expect(r.repo.branchExists("main"))
    }

    @Test func everyRemovalEntryPointRefusesThrowaway() async throws {
        let fake = FakeGitWorktree()
        let repo = TempRepo.make()
        fake.repos[repo.path] = RepoInfo(path: repo.path, name: "repo", currentBranch: "main", defaultBranch: "main")
        let store = try memStore()
        try store.insert(Repo(id: "r1", name: "repo", path: repo.path, createdAt: T0))
        let svc = ProjectService(store: store, git: fake, now: { T0 + 1 })
        let id = try await svc.ensureThrowaway(repoId: "r1").id
        #expect(id == "throwaway:r1")
        // service (by project id): reserved before any store or git call, even if the row were archived
        #expect(throws: ProjectError.reserved) { try svc.archive(projectId: id) }
        await #expect(throws: ProjectError.reserved) { _ = try await svc.resume(projectId: id) }
        await #expect(throws: ProjectError.reserved) { _ = try await svc.recreateWorktree(projectId: id) }
        for deleteBranch in [false, true] {
            await #expect(throws: ProjectError.reserved) { try await svc.removeWorktree(projectId: id, deleteBranch: deleteBranch) }
        }
        // store
        #expect(throws: ProjectError.reserved) { try store.archiveProject(id: id, now: T0 + 5) }
        #expect(throws: ProjectError.reserved) { try store.renameProject(id: id, name: "Mine") }
        #expect(throws: ProjectError.reserved) { try store.setProjectStatus(id: id, .archived) }
        // git layer (Fake), with the repo path as the worktree
        for deleteBranch in [false, true] {
            await #expect(throws: GitWorktreeError.mainWorktree(path: repo.path)) { try await fake.removeWorktree(repoPath: repo.path, worktreePath: repo.path, deleteBranch: deleteBranch) }
        }
        await #expect(throws: GitWorktreeError.mainWorktree(path: repo.path)) { try await fake.restoreWorktree(repoPath: repo.path, branch: "main", worktreePath: repo.path) }
        await #expect(throws: GitWorktreeError.mainWorktree(path: repo.path)) { _ = try await fake.createWorktree(WorktreeRequest(repoPath: repo.path, branch: "x", worktreePath: repo.path)) }
        #expect(fake.calls.isEmpty, "nothing was recorded as a git mutation")
        let row = try #require(try store.project(id: id))
        #expect(row.status == .live && row.name == "Throwaway")
    }

    @Test func realGitLayerRefusesAndTheCheckoutSurvives() async throws {
        let r = try await rig()
        let git = r.git, path = r.repo.path
        for deleteBranch in [false, true] {
            await #expect(throws: GitWorktreeError.mainWorktree(path: path)) { try await git.removeWorktree(repoPath: path, worktreePath: path, deleteBranch: deleteBranch) }
            await #expect(throws: ProjectError.reserved) { try await r.svc.removeWorktree(projectId: r.project.id, deleteBranch: deleteBranch) }
        }
        await #expect(throws: GitWorktreeError.mainWorktree(path: path)) { try await git.restoreWorktree(repoPath: path, branch: "main", worktreePath: path) }
        await #expect(throws: GitWorktreeError.mainWorktree(path: path)) { _ = try await git.createWorktree(WorktreeRequest(repoPath: path, branch: "x", worktreePath: path)) }
        await #expect(throws: ProjectError.reserved) { _ = try await r.svc.recreateWorktree(projectId: r.project.id) }
        await #expect(throws: ProjectError.reserved) { try r.svc.archive(projectId: r.project.id) }
        intact(r)
        #expect(!r.repo.branchExists("x") && r.repo.git("worktree", "list").split(separator: "\n").count == 1)
    }

    /// A git that would happily run `worktree remove/add` and `branch -d/-D` must never be asked to: the check is ours, not git's.
    @Test func removeWorktreeRefusesMainPathEvenWhenGitWould() async throws {
        let repo = TempRepo.make(commits: 2)
        let log = repo.root + "/git-calls.log", script = repo.root + "/git-wrapper.sh"
        let body = """
        #!/bin/sh
        case " $* " in *" worktree remove "*|*" worktree add "*|*" worktree prune "*|*" branch -D "*|*" branch -d "*|*" worktree move "*) echo "$*" >> '\(log)'; exit 0;; esac
        exec /usr/bin/git "$@"
        """
        try body.write(toFile: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script)
        let git = ProcessGitWorktree(gitPath: script)
        for deleteBranch in [false, true] {
            await #expect(throws: GitWorktreeError.mainWorktree(path: repo.path)) { try await git.removeWorktree(repoPath: repo.path, worktreePath: repo.path, deleteBranch: deleteBranch) }
        }
        await #expect(throws: GitWorktreeError.mainWorktree(path: repo.path)) { try await git.restoreWorktree(repoPath: repo.path, branch: "main", worktreePath: repo.path) }
        await #expect(throws: GitWorktreeError.mainWorktree(path: repo.path)) { _ = try await git.createWorktree(WorktreeRequest(repoPath: repo.path, branch: "x", worktreePath: repo.path)) }
        #expect(!FileManager.default.fileExists(atPath: log), "git was never asked to mutate worktrees or branches")
        #expect(FileManager.default.fileExists(atPath: repo.path + "/.git") && repo.branchExists("main"))
    }

    @Test func createProjectRefusesMainPathAsWorktree() async throws {
        let repo = TempRepo.make()
        let store = try memStore()
        let svc = ProjectService(store: store, git: ProcessGitWorktree(), now: { T0 })
        let link = repo.root + "/alias"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: repo.path)
        for wt in [repo.path, link, repo.path + "/"] {
            await #expect(throws: ProjectError.reserved, "\(wt)") { _ = try await svc.createProject(NewProjectRequest(name: "Main", repoPath: repo.path, branch: "x", worktreePath: wt)) }
        }
        #expect(try store.repos().isEmpty && !repo.branchExists("x"), "no row, no branch")
        #expect(try store.sidebarSnapshot(now: T0).groups.isEmpty)
    }

    @Test func preflightReportsMainWorktreeNotPathExists() async throws {
        let repo = TempRepo.make()
        let req = WorktreeRequest(repoPath: repo.path, branch: "feature-z", worktreePath: repo.path)
        let real = await ProcessGitWorktree().preflight(req)
        #expect(real.contains(.mainWorktree(path: repo.path)) && !real.contains(.pathExists(repo.path)))
        let fake = FakeGitWorktree()
        fake.repos[repo.path] = RepoInfo(path: repo.path, name: "repo", currentBranch: "main", defaultBranch: "main")
        fake.existingPaths = [repo.path]
        let f = await fake.preflight(req)
        #expect(f.contains(.mainWorktree(path: repo.path)) && !f.contains(.pathExists(repo.path)))
        // a normal sibling is unaffected
        let ok = await ProcessGitWorktree().preflight(WorktreeRequest(repoPath: repo.path, branch: "feature-z", worktreePath: repo.sibling("repo-z")))
        #expect(ok.isEmpty)
    }

    @Test func ensureRefusesLinkedWorktreeRepoRow() async throws {
        let fake = FakeGitWorktree()
        fake.repos["/code/pay"] = RepoInfo(path: "/code/pay", name: "pay", currentBranch: "main", defaultBranch: "main")
        fake.linkedWorktrees["/code/pay-b1"] = "/code/pay"
        let store = try memStore()
        try store.insert(Repo(id: "r1", name: "pay-b1", path: "/code/pay-b1", createdAt: T0))
        let svc = ProjectService(store: store, git: fake, now: { T0 })
        let e = await anyErrorAsync { _ = try await svc.ensureThrowaway(repoId: "r1") }
        guard case ProjectError.notMainCheckout? = e as? ProjectError else { Issue.record("expected notMainCheckout, got \(String(describing: e))"); return }
        #expect(try store.project(id: "throwaway:r1") == nil && fake.calls.isEmpty)
    }

    @Test func ensureErrorsFromInspectRepoPropagate() async throws {
        let fake = FakeGitWorktree()   // knows no repos: notAGitRepo
        let store = try memStore()
        try store.insert(Repo(id: "r1", name: "pay", path: "/code/pay", createdAt: T0))
        let svc = ProjectService(store: store, git: fake, now: { T0 })
        await #expect(throws: GitWorktreeError.notAGitRepo(path: "/code/pay")) { _ = try await svc.ensureThrowaway(repoId: "r1") }
        await #expect(throws: StoreError.notFound("zz")) { _ = try await svc.ensureThrowaway(repoId: "zz") }
        #expect(try store.project(id: "throwaway:r1") == nil)
    }

    @Test func relocateRepoIsAllowedAndEnsureRepairsThePath() async throws {
        let fake = FakeGitWorktree()
        for p in ["/code/pay", "/new/pay"] { fake.repos[p] = RepoInfo(path: p, name: "pay", currentBranch: "main", defaultBranch: "main") }
        let store = try memStore()
        try store.insert(Repo(id: "r1", name: "pay", path: "/code/pay", createdAt: T0))
        let svc = ProjectService(store: store, git: fake, now: { T0 })
        try await svc.ensureThrowaway(repoId: "r1")
        _ = try await svc.relocateRepo(repoId: "r1", to: "/new/pay")
        #expect(try await svc.ensureThrowaway(repoId: "r1").worktreePath == "/new/pay")
    }

    @Test func messagesAreExact() {
        #expect(GitWorktreeError.mainWorktree(path: "/code/pay").message == "/code/pay is the repository's main checkout. Wheelhouse never removes or replaces it.")
    }
}
