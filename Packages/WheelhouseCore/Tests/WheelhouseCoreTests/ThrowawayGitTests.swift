import Foundation
import Testing
@testable import WheelhouseCore

// docs/contracts/mt.md T4: a throwaway only ever runs inspectRepo + status (read-only); missing checkout is .repoMissing.

@Suite struct ThrowawayGitTests {
    func fakeSetup(path: String = "/code/pay") throws -> (FakeGitWorktree, WheelhouseStore, ProjectService) {
        let fake = FakeGitWorktree()
        fake.repos[path] = RepoInfo(path: path, name: "pay", currentBranch: "main", defaultBranch: "main")
        let store = try memStore()
        try store.insert(Repo(id: "r1", name: "pay", path: path, createdAt: T0))
        return (fake, store, ProjectService(store: store, git: fake, now: { T0 }))
    }

    @Test func throwawayFlowCallsOnlyStatusAndInspect() async throws {
        let (fake, store, svc) = try fakeSetup()
        fake.statuses["/code/pay"] = WorktreeStatus(health: .ok, branch: "main", isDirty: true)
        let p = try await svc.ensureThrowaway(repoId: "r1")
        _ = try await svc.inspect(projectId: p.id)
        _ = await svc.mainCheckoutStatus(repoId: "r1")
        try await svc.ensureThrowaway(repoId: "r1")
        #expect(fake.calls.isEmpty, "no create/restore/remove, i.e. no git worktree mutation")
        // the row stays what ensure wrote: no branch, so no branch-based feature can apply
        #expect(try store.project(id: p.id)?.branch == nil)
    }

    @Test func inspectReturnsNoDocs() async throws {
        let repo = TempRepo.make()
        for f in ["docs/plans/throwaway.md", "docs/throwaway.md", "PLAN.md", "WHEELHOUSE_PLAN.md", "plan.md"] {
            let u = URL(fileURLWithPath: repo.path + "/" + f)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "x".write(to: u, atomically: true, encoding: .utf8)
        }
        let store = try memStore()
        try store.insert(Repo(id: "r1", name: "repo", path: repo.path, createdAt: T0))
        let svc = ProjectService(store: store, git: ProcessGitWorktree(), now: { T0 })
        let p = try await svc.ensureThrowaway(repoId: "r1")
        let i = try await svc.inspect(projectId: p.id)
        #expect(i.docs.isEmpty && i.status.health == .ok && i.status.branch == "main")
    }

    @Test func missingCheckoutMapsToRepoMissing() async throws {
        let (fake, _, svc) = try fakeSetup()
        for h in [WorktreeHealth.repoMissing, .worktreeMissing, .branchMissing] {
            fake.statuses["/code/pay"] = WorktreeStatus(health: h)
            #expect(await svc.mainCheckoutStatus(repoId: "r1").health == .repoMissing, "\(h)")
        }
        fake.statuses["/code/pay"] = WorktreeStatus(health: .notAGitRepo)
        #expect(await svc.mainCheckoutStatus(repoId: "r1").health == .notAGitRepo)
        fake.statuses["/code/pay"] = WorktreeStatus(health: .ok, branch: "dev", isDirty: true)
        let s = await svc.mainCheckoutStatus(repoId: "r1")
        #expect(s == WorktreeStatus(health: .ok, branch: "dev", isDirty: true))
        #expect(await svc.mainCheckoutStatus(repoId: "unknown").health == .repoMissing, "never throws")
        // real git, folder gone
        let store = try memStore()
        try store.insert(Repo(id: "gone", name: "gone", path: "/nonexistent/\(UUID().uuidString)", createdAt: T0))
        let real = ProjectService(store: store, git: ProcessGitWorktree(), now: { T0 })
        #expect(await real.mainCheckoutStatus(repoId: "gone").health == .repoMissing)
    }

    @Test func statusReportsBranchAndDirtyReadOnly() async throws {
        let repo = TempRepo.make(commits: 2)
        let store = try memStore()
        try store.insert(Repo(id: "r1", name: "repo", path: repo.path, createdAt: T0))
        let svc = ProjectService(store: store, git: ProcessGitWorktree(), now: { T0 })
        func mtime() -> Date? { (try? FileManager.default.attributesOfItem(atPath: repo.path + "/.git/index"))?[.modificationDate] as? Date }
        let clean = await svc.mainCheckoutStatus(repoId: "r1")
        #expect(clean.health == .ok && clean.branch == "main" && !clean.isDirty)
        // touch a tracked file's stat data without changing content: a refreshing `git status` would rewrite the index
        let tracked = repo.path + "/file1.txt"
        let content = try String(contentsOfFile: tracked, encoding: .utf8)
        try await Task.sleep(for: .milliseconds(1100))
        try content.write(toFile: tracked, atomically: false, encoding: .utf8)
        let before = mtime()
        #expect(before != nil)
        _ = await svc.mainCheckoutStatus(repoId: "r1")
        try "dirty\n".write(toFile: repo.path + "/untracked.txt", atomically: true, encoding: .utf8)
        let dirty = await svc.mainCheckoutStatus(repoId: "r1")
        #expect(dirty.isDirty && dirty.health == .ok && dirty.branch == "main")
        #expect(mtime() == before, ".git/index untouched: inspection takes no index lock and writes nothing")
        repo.git("checkout", "--detach", "-q")
        let detached = await svc.mainCheckoutStatus(repoId: "r1")
        #expect(detached.health == .ok && detached.branch == nil, "detached HEAD has no branch name")
    }
}
