import Foundation
import Testing
@testable import WheelhouseCore

// docs/contracts/m4b.md: ProjectService.repoChoices. Fakes, plus one real temp repo with `git worktree add` (isolated HOME/GIT_CONFIG_*).

private func info(_ p: String, branch: String? = "main") -> RepoInfo {
    RepoInfo(path: p, name: URL(fileURLWithPath: p).lastPathComponent, currentBranch: branch, defaultBranch: "main")
}

@Suite struct M4bRepoChoicesTests {
    func setup(_ s: WheelhouseStore) -> (FakeGitWorktree, ProjectService) {
        let g = FakeGitWorktree()
        return (g, ProjectService(store: s, git: g, now: { T0 }, newID: { UUID().uuidString }))
    }

    @Test func linkedWorktreeFoldsIntoMainRepoListedOnceWithCount() async throws {
        let s = try memStore(); try addRepoRow(s, "r1", "pay", path: "/c/pay"); try addRepoRow(s, "r2", "pay-wt", path: "/c/pay-wt")
        let (g, svc) = setup(s)
        g.repos["/c/pay"] = info("/c/pay", branch: "dev")
        g.linkedWorktrees["/c/pay-wt"] = "/c/pay"
        let c = await svc.repoChoices(known: try s.repos())
        #expect(c.count == 1)
        #expect(c[0].path == "/c/pay" && c[0].id == "/c/pay" && c[0].name == "pay" && c[0].currentBranch == "dev")
        #expect(c[0].worktreeCount == 2 && c[0].knownRepoId == "r1")
    }

    @Test func onlyLinkedRowKnownStillResolvesToMainAndFindsItsRow() async throws {
        let s = try memStore(); try addRepoRow(s, "r2", "pay-wt", path: "/c/pay-wt")
        let (g, svc) = setup(s)
        g.repos["/c/pay"] = info("/c/pay"); g.linkedWorktrees["/c/pay-wt"] = "/c/pay"
        let c = await svc.repoChoices(known: try s.repos())
        #expect(c.map(\.path) == ["/c/pay"])
        #expect(c[0].knownRepoId == nil)   // no row owns the main checkout
    }

    @Test func unresolvableRowsAreDroppedAndNeverThrow() async throws {
        let s = try memStore(); try addRepoRow(s, "r1", "pay", path: "/c/pay"); try addRepoRow(s, "r2", "gone", path: "/c/gone")
        let (g, svc) = setup(s)
        g.repos["/c/pay"] = info("/c/pay")
        let c = await svc.repoChoices(known: try s.repos())
        #expect(c.map(\.path) == ["/c/pay"])
        #expect(await svc.repoChoices(known: []).isEmpty)
    }

    @Test func gitFailureDropsRowInsteadOfThrowing() async throws {
        let s = try memStore(); try addRepoRow(s, "r1", "pay", path: "/c/pay")
        let (g, svc) = setup(s)
        g.repos["/c/pay"] = info("/c/pay"); g.failNext = .gitFailed(stderr: "boom")
        #expect(await svc.repoChoices(known: try s.repos()).isEmpty)
    }

    @Test func orderedByMostRecentActivityThenName() async throws {
        let s = try memStore()
        for (id, n) in [("r1", "bravo"), ("r2", "alpha"), ("r3", "charlie"), ("r4", "delta")] { try addRepoRow(s, id, n, path: "/c/\(n)") }
        try addProjectRow(s, "p3", repo: "r3", active: T0 + 100)
        // r1, r2, r4 have no projects: same createdAt -> name order
        let (g, svc) = setup(s)
        for n in ["alpha", "bravo", "charlie", "delta"] { g.repos["/c/\(n)"] = info("/c/\(n)") }
        #expect(await svc.repoChoices(known: try s.repos()).map(\.name) == ["charlie", "alpha", "bravo", "delta"])
        try addProjectRow(s, "p4", repo: "r4", active: T0 + 200)
        #expect(await svc.repoChoices(known: try s.repos()).map(\.name) == ["delta", "charlie", "alpha", "bravo"])
    }

    @Test func realLinkedWorktreePathResolvesToMainCheckout() async throws {
        let r = TempRepo.make(commits: 1)
        let wt = r.sibling("repo-feature")
        r.git("worktree", "add", "-q", "-b", "feature", wt)
        let git = ProcessGitWorktree()
        let main = try await git.inspectRepo(at: wt)
        #expect(main.path == r.path)
        #expect(main.requestedPath == wt)
        #expect(main.worktreeCount == 2)
        let direct = try await git.inspectRepo(at: r.path)
        #expect(direct.path == r.path && direct.worktreeCount == 2)

        let s = try memStore()
        try s.addRepo(path: wt, name: "repo-feature", now: T0)
        try s.addRepo(path: r.path, name: "repo", now: T0)
        let choices = await ProjectService(store: s, git: git).repoChoices(known: try s.repos())
        #expect(choices.count == 1 && choices[0].path == r.path && choices[0].worktreeCount == 2)
        #expect(choices[0].knownRepoId == (try s.repo(path: r.path))?.id)
    }
}
