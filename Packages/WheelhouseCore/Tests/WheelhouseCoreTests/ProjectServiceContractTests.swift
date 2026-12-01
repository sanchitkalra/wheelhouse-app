import Foundation
import Testing
@testable import WheelhouseCore

// docs/contracts/m4.md section 2 (ProjectService). Fakes + in-memory DB, plus real-git end-to-end tests on temp repos.
// Ambiguity: FakeGitWorktree behaviour beyond the documented fields is assumed (repos[path] answers inspectRepo,
// statuses[worktreePath] answers status, create/restore/remove append to `calls`).

private let REPO = "/code/payments-service", WT = "/code/payments-service-kyc"

private func makeFake() -> FakeGitWorktree {
    let f = FakeGitWorktree()
    f.repos[REPO] = RepoInfo(path: REPO, name: "payments-service", currentBranch: "main", defaultBranch: "main")
    f.branches[REPO] = ["main"]
    return f
}
private func newReq(name: String = "Bio-KYC retry flow", repo: String = REPO, branch: String = "kyc", wt: String = WT) -> NewProjectRequest {
    NewProjectRequest(name: name, repoPath: repo, branch: branch, worktreePath: wt, baseBranch: nil)
}
private func svc(_ s: WheelhouseStore, _ g: any GitWorktree, now: Int = T0 + 100, id: String = "proj-1") -> ProjectService {
    ProjectService(store: s, git: g, now: { now }, newID: { id })
}
private func okStatus(_ h: WorktreeHealth = .ok) -> WorktreeStatus { WorktreeStatus(health: h, branch: "kyc", isDirty: false, ahead: nil, behind: nil) }

@Suite struct ProjectServiceContractTests {

    @Test func createProjectWritesRepoAndProjectRows() async throws {
        let s = try memStore(), g = makeFake()
        let p = try await svc(s, g).createProject(newReq(name: "  Bio-KYC retry flow  "))
        #expect(p.id == "proj-1" && p.name == "Bio-KYC retry flow" && p.branch == "kyc" && p.worktreePath == WT)
        #expect(p.status == .live && p.createdAt == T0 + 100 && p.lastActiveAt == T0 + 100)
        let repo = try #require(try s.repo(path: REPO))
        #expect(repo.name == "payments-service" && p.repoId == repo.id)
        #expect(try s.project(id: "proj-1") == p)
        #expect(g.calls.count == 1 && g.calls[0] == "create kyc \(WT)")
    }

    @Test func createProjectReusesExistingRepoRow() async throws {
        let s = try memStore(), g = makeFake()
        let existing = try s.addRepo(path: REPO, name: nil, now: T0)
        let a = try await svc(s, g, id: "a").createProject(newReq(branch: "one", wt: WT + "-1"))
        let b = try await svc(s, g, id: "b").createProject(newReq(branch: "two", wt: WT + "-2"))
        #expect(a.repoId == existing.id && b.repoId == existing.id)
        #expect(try s.repos().count == 1)
    }

    @Test func createProjectBlankOrOverlongNameThrowsEmptyNameBeforeGit() async throws {
        let s = try memStore(), g = makeFake()
        for bad in ["", "   ", String(repeating: "n", count: 81)] {
            let e = await anyErrorAsync { _ = try await svc(s, g).createProject(newReq(name: bad)) }
            #expect(e as? StoreError == .emptyName, "name length \(bad.count)")
        }
        #expect(g.calls.isEmpty)
        #expect(try s.repos().isEmpty)
        _ = try await svc(s, g).createProject(newReq(name: String(repeating: "n", count: 80)))      // boundary ok
    }

    @Test func createProjectGitFailureWritesNothing() async throws {
        let s = try memStore(), g = makeFake()
        g.failNext = .branchExists("kyc")
        let e = await anyErrorAsync { _ = try await svc(s, g).createProject(newReq()) }
        #expect(e as? GitWorktreeError == .branchExists("kyc"))
        #expect(try s.repos().isEmpty)
        #expect(try s.sidebarSnapshot(now: T0).groups.isEmpty)
        #expect(try s.archivedProjects(repoId: nil).isEmpty)
        #expect(try s.project(id: "proj-1") == nil)
    }

    @Test func createProjectStoreFailureReportsSavedFailedAndKeepsWorktree() async throws {
        let s = try memStore(), g = makeFake()
        let repo = try s.addRepo(path: REPO, name: nil, now: T0)
        try addProjectRow(s, "dup", repo: repo.id)                                   // newID collides -> insert fails
        let e = await anyErrorAsync { _ = try await svc(s, g, id: "dup").createProject(newReq()) }
        #expect(e as? ProjectError == .savedFailed(worktreePath: WT))
        #expect(g.calls.contains("create kyc \(WT)"))
        #expect(!g.calls.contains { $0.hasPrefix("remove") })                        // nothing deleted
    }

    @Test func archiveEndsOpenSessionsKeepsGitUntouched() throws {
        let s = try baseStore(), g = makeFake()
        try addSession(s, "o", start: T0, state: .working)
        try svc(s, g, now: T0 + 500).archive(projectId: "p1")
        #expect(try s.project(id: "p1")?.status == .archived)
        let o = try #require(try s.session(id: "o"))
        #expect(o.endedAt == T0 + 500 && o.state == .idle)
        #expect(g.calls.isEmpty)
    }

    @Test func archiveUnknownProjectThrowsNotFound() throws {
        let s = try memStore()
        let e = anyError { try svc(s, makeFake()).archive(projectId: "nope") }
        #expect(e as? ProjectError == .notFound("nope"))
    }

    @Test func resumeUnarchivesAndInspects() async throws {
        let s = try memStore(), g = makeFake(); try addRepoRow(s, "r1", path: REPO)
        try addProjectRow(s, "p1", status: .archived, active: T0, branch: "kyc", worktree: WT)
        g.statuses[WT] = okStatus()
        let insp = try await svc(s, g, now: T0 + 900).resume(projectId: "p1")
        let p = try #require(try s.project(id: "p1"))
        #expect(p.status == .live && p.lastActiveAt == T0 + 900)
        #expect(insp.status.health == .ok)
        #expect(!g.calls.contains { $0.hasPrefix("create") || $0.hasPrefix("restore") || $0.hasPrefix("remove") })
    }

    @Test func resumeWithMissingWorktreeStillUnarchives() async throws {
        let s = try memStore(), g = makeFake(); try addRepoRow(s, "r1", path: REPO)
        try addProjectRow(s, "p1", status: .archived, branch: "kyc", worktree: WT)
        g.statuses[WT] = okStatus(.worktreeMissing)
        let insp = try await svc(s, g, now: T0 + 900).resume(projectId: "p1")
        #expect(insp.status.health == .worktreeMissing)
        #expect(try s.project(id: "p1")?.status == .live)
        #expect(g.calls.isEmpty)                                                      // no auto-repair
    }

    @Test func resumeUnknownProjectThrowsNotFound() async throws {
        let e = await anyErrorAsync { _ = try await svc(try memStore(), makeFake()).resume(projectId: "nope") }
        #expect(e as? ProjectError == .notFound("nope"))
    }

    @Test func recreateWorktreeFromMissingAndFromMissingBranch() async throws {
        let s = try memStore(), g = makeFake(); try addRepoRow(s, "r1", path: REPO)
        try addProjectRow(s, "p1", branch: "kyc", worktree: WT)
        g.statuses[WT] = okStatus(.worktreeMissing)
        _ = try await svc(s, g).recreateWorktree(projectId: "p1")
        #expect(g.calls.count == 1 && g.calls[0].hasPrefix("restore") && g.calls[0].contains("kyc") && g.calls[0].contains(WT), "\(g.calls)")
        let g2 = makeFake()                                                            // fresh fake: the first one now "has" WT
        g2.statuses[WT] = okStatus(.branchMissing)
        _ = try await svc(s, g2).recreateWorktree(projectId: "p1")
        #expect(g2.calls == ["create kyc \(WT)"], "\(g2.calls)")
    }

    @Test func recreateWorktreePropagatesTypedError() async throws {
        let s = try memStore(), g = makeFake(); try addRepoRow(s, "r1", path: REPO)
        try addProjectRow(s, "p1", branch: "kyc", worktree: WT)
        g.statuses[WT] = okStatus(.worktreeMissing)
        g.failNext = .pathExists(WT)
        let e = await anyErrorAsync { _ = try await svc(s, g).recreateWorktree(projectId: "p1") }
        #expect(e as? GitWorktreeError == .pathExists(WT))
    }

    @Test func relocateRepoUpdatesPath() async throws {
        let s = try memStore(), g = makeFake(); try addRepoRow(s, "r1", path: "/old")
        g.repos["/moved/payments"] = RepoInfo(path: "/moved/payments", name: "payments", currentBranch: "main", defaultBranch: "main")
        let r = try await svc(s, g).relocateRepo(repoId: "r1", to: "/moved/payments")
        #expect(r.id == "r1" && r.path == "/moved/payments")
        #expect(try s.repo(id: "r1")?.path == "/moved/payments")
    }

    @Test func relocateRepoToPathOwnedByAnotherRowThrowsDuplicate() async throws {
        let s = try memStore(), g = makeFake(); try addRepoRow(s, "r1", path: "/old"); try addRepoRow(s, "r2", path: "/taken")
        g.repos["/taken"] = RepoInfo(path: "/taken", name: "taken", currentBranch: "main", defaultBranch: "main")
        let e = await anyErrorAsync { _ = try await svc(s, g).relocateRepo(repoId: "r1", to: "/taken") }
        if case .duplicateRepoPath? = e as? StoreError {} else { Issue.record("expected duplicateRepoPath, got \(String(describing: e))") }
        #expect(try s.repo(id: "r1")?.path == "/old")
    }

    @Test func removeWorktreeRequiresArchived() async throws {
        let s = try memStore(), g = makeFake(); try addRepoRow(s, "r1", path: REPO)
        try addProjectRow(s, "p1", branch: "kyc", worktree: WT)
        let e = await anyErrorAsync { try await svc(s, g).removeWorktree(projectId: "p1", deleteBranch: false) }
        #expect(e as? ProjectError == .mustBeArchived)
        #expect(!g.calls.contains { $0.hasPrefix("remove") })
        try s.archiveProject(id: "p1", now: T0 + 1)
        try await svc(s, g).removeWorktree(projectId: "p1", deleteBranch: true)
        #expect(g.calls.contains { $0.hasPrefix("remove") && $0.contains(WT) })
        let p = try #require(try s.project(id: "p1"))
        #expect(p.branch == "kyc" && p.worktreePath == WT && p.status == .archived)      // columns intact
        let e2 = await anyErrorAsync { try await svc(s, g).removeWorktree(projectId: "nope", deleteBranch: false) }
        #expect(e2 as? ProjectError == .notFound("nope"))
    }

    @Test func inspectFallsBackToRepoRootDocsWithoutWorktree() async throws {
        let r = TempRepo.make()
        try "# plan".write(toFile: r.path + "/PLAN.md", atomically: true, encoding: .utf8)
        let s = try memStore(), g = makeFake()
        try addRepoRow(s, "r1", path: r.path)
        try addProjectRow(s, "p1", name: "Debug")                                        // no branch, no worktree (M3 debug project)
        let insp = try await svc(s, g).inspect(projectId: "p1")
        #expect(insp.docs.contains { $0.kind == .plan && $0.label == "PLAN.md" && $0.path.hasSuffix("/PLAN.md") })
    }

    // MARK: real git

    @Test func createProjectEndToEndWithTempRepo() async throws {
        let r = TempRepo.make(commits: 2), s = try memStore()
        let wt = r.sibling("repo-bio-kyc")
        let service = ProjectService(store: s, git: ProcessGitWorktree())
        let p = try await service.createProject(NewProjectRequest(name: "Bio KYC", repoPath: r.path, branch: "bio-kyc", worktreePath: wt, baseBranch: nil))
        #expect(p.branch == "bio-kyc" && p.worktreePath == wt && p.status == .live)
        #expect(FileManager.default.fileExists(atPath: wt + "/file2.txt") && r.branchExists("bio-kyc"))
        #expect(try s.repo(path: r.path)?.name == "repo")
        // same repo through a symlink dedupes by canonical path
        let link = r.sibling("link"); try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: r.path)
        let p2 = try await service.createProject(NewProjectRequest(name: "Second", repoPath: link, branch: "second", worktreePath: r.sibling("repo-second"), baseBranch: nil))
        #expect(p2.repoId == p.repoId)
        #expect(try s.repos().count == 1)
        // conflict: nothing written
        let e = await anyErrorAsync { _ = try await service.createProject(NewProjectRequest(name: "Dup", repoPath: r.path, branch: "bio-kyc", worktreePath: r.sibling("repo-dup"), baseBranch: nil)) }
        #expect(e as? GitWorktreeError == .branchExists("bio-kyc"))
        #expect(!FileManager.default.fileExists(atPath: r.sibling("repo-dup")))
        #expect(try s.sidebarSnapshot(now: T0).groups.first?.live.count == 2)
    }

    @Test func archiveNeverTouchesWorktreeFolderOrBranch() async throws {
        let r = TempRepo.make(), s = try memStore()
        let wt = r.sibling("repo-keep")
        let service = ProjectService(store: s, git: ProcessGitWorktree())
        let p = try await service.createProject(NewProjectRequest(name: "Keep", repoPath: r.path, branch: "keep", worktreePath: wt, baseBranch: nil))
        try "wip".write(toFile: wt + "/wip.txt", atomically: true, encoding: .utf8)     // dirty work must survive too
        let before = r.git("for-each-ref") + r.git("worktree", "list", "--porcelain")
        try service.archive(projectId: p.id)
        #expect(try s.project(id: p.id)?.status == .archived)
        #expect(FileManager.default.fileExists(atPath: wt + "/wip.txt") && r.branchExists("keep"))
        #expect(r.git("for-each-ref") + r.git("worktree", "list", "--porcelain") == before)
        // resume with real git: live again, doc links found, still no repair needed
        try "# p".write(toFile: wt + "/PLAN.md", atomically: true, encoding: .utf8)
        let insp = try await service.resume(projectId: p.id)
        #expect(insp.status.health == .ok && insp.status.isDirty && insp.docs.contains { $0.label == "PLAN.md" })
        // archived-only removal refuses the dirty tree
        try service.archive(projectId: p.id)
        let e = await anyErrorAsync { try await service.removeWorktree(projectId: p.id, deleteBranch: false) }
        if case .dirtyTree? = e as? GitWorktreeError {} else { Issue.record("expected dirtyTree, got \(String(describing: e))") }
        #expect(FileManager.default.fileExists(atPath: wt))
    }
}
