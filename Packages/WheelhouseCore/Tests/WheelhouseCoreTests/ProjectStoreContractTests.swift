import Foundation
import Testing
@testable import WheelhouseCore

// docs/contracts/m4.md section 3 (repos + projects). In-memory DB.
@Suite struct ProjectStoreContractTests {

    // MARK: repos

    @Test func addRepoIsIdempotentByPath() throws {
        let s = try memStore()
        let a = try s.addRepo(path: "/code/payments", name: nil, now: T0)
        let b = try s.addRepo(path: "/code/payments", name: "Other", now: T0 + 10)
        #expect(a.id == b.id)
        #expect(a.name == "payments" && a.createdAt == T0)
        #expect(try s.repos().count == 1)
        #expect(try s.repo(path: "/code/payments")?.id == a.id)
        #expect(try s.repo(path: "/nope") == nil)
    }

    @Test func addRepoUsesGivenName() throws {
        let s = try memStore()
        #expect(try s.addRepo(path: "/code/x", name: "Pretty", now: T0).name == "Pretty")
    }

    @Test func updateRepoPathChangesPath() throws {
        let s = try memStore()
        let a = try s.addRepo(path: "/old", name: nil, now: T0)
        try s.updateRepoPath(id: a.id, path: "/new")
        #expect(try s.repo(id: a.id)?.path == "/new" && (try s.repo(path: "/old")) == nil)
    }

    @Test func updateRepoPathDuplicateThrows() throws {
        let s = try memStore()
        _ = try s.addRepo(path: "/a", name: nil, now: T0)
        let b = try s.addRepo(path: "/b", name: nil, now: T0)
        let e = anyError { try s.updateRepoPath(id: b.id, path: "/a") }
        if case .duplicateRepoPath? = e as? StoreError {} else { Issue.record("expected duplicateRepoPath, got \(String(describing: e))") }
        #expect(try s.repo(id: b.id)?.path == "/b")
    }

    @Test func reposListsAll() throws {
        let s = try memStore()
        _ = try s.addRepo(path: "/a", name: nil, now: T0); _ = try s.addRepo(path: "/b", name: nil, now: T0)
        #expect(Set(try s.repos().map(\.path)) == ["/a", "/b"])
    }

    // MARK: projects

    @Test func createProjectTrimsAndRejectsBlankName() throws {
        let s = try memStore(); try addRepoRow(s, "r1")
        let p = try s.createProject(repoId: "r1", name: "  Bio KYC  ", branch: "bio-kyc", worktreePath: "/w", id: "p1", now: T0)
        #expect(p.name == "Bio KYC" && p.status == .live && p.branch == "bio-kyc" && p.worktreePath == "/w")
        #expect(p.createdAt == T0 && p.lastActiveAt == T0 && p.id == "p1" && p.repoId == "r1")
        #expect(try s.project(id: "p1") == p)
        for blank in ["", "   ", "\n\t "] {
            #expect(anyError { _ = try s.createProject(repoId: "r1", name: blank, branch: nil, worktreePath: nil, id: "p2", now: T0) } as? StoreError == .emptyName)
        }
        #expect(try s.project(id: "p2") == nil)
    }

    @Test func renameProjectKeepsBranchAndWorktree() throws {
        let s = try memStore(); try addRepoRow(s, "r1")
        _ = try s.createProject(repoId: "r1", name: "Old", branch: "b", worktreePath: "/w", id: "p1", now: T0)
        try s.renameProject(id: "p1", name: "  New name ")
        let p = try #require(try s.project(id: "p1"))
        #expect(p.name == "New name" && p.branch == "b" && p.worktreePath == "/w")
    }

    @Test func archiveProjectEndsOpenSessionsAndKeepsLastActive() throws {
        let s = try baseStore(); try addProjectRow(s, "p2", active: T0 + 7)
        try addSession(s, "open1", start: T0, state: .working)
        try addSession(s, "open2", start: T0 + 1, state: .waiting, reason: "Permission")
        try addSession(s, "closed", start: T0, end: T0 + 50, state: .error)
        try s.archiveProject(id: "p1", now: T0 + 500)
        let p = try #require(try s.project(id: "p1"))
        #expect(p.status == .archived && p.lastActiveAt == T0)
        for id in ["open1", "open2"] {
            let x = try #require(try s.session(id: id))
            #expect(x.endedAt == T0 + 500 && x.state == .idle && x.stateReason == nil, "\(id)")
        }
        let c = try #require(try s.session(id: "closed"))
        #expect(c.endedAt == T0 + 50 && c.state == .error)       // already ended: untouched
        #expect(try s.openSessions(projectId: "p1").isEmpty)
    }

    @Test func archiveProjectLeavesOtherProjectsAlone() throws {
        let s = try baseStore(); try addProjectRow(s, "p2", active: T0 + 7)
        try addSession(s, "other", "p2", start: T0, state: .working)
        try s.archiveProject(id: "p1", now: T0 + 500)
        #expect(try s.project(id: "p2")?.status == .live && (try s.project(id: "p2"))?.lastActiveAt == T0 + 7)
        let o = try #require(try s.session(id: "other"))
        #expect(o.endedAt == nil && o.state == .working)
    }

    @Test func unarchiveSetsLiveAndLastActive() throws {
        let s = try baseStore()
        try s.archiveProject(id: "p1", now: T0 + 5)
        try s.unarchiveProject(id: "p1", now: T0 + 900)
        let p = try #require(try s.project(id: "p1"))
        #expect(p.status == .live && p.lastActiveAt == T0 + 900)
    }

    @Test func archivedProjectsOrderedAndFilteredByRepo() throws {
        let s = try memStore(); try addRepoRow(s, "r1"); try addRepoRow(s, "r2")
        try addProjectRow(s, "old", repo: "r1", status: .archived, active: T0 + 1)
        try addProjectRow(s, "new", repo: "r1", status: .archived, active: T0 + 9)
        try addProjectRow(s, "other", repo: "r2", status: .archived, active: T0 + 5)
        try addProjectRow(s, "live", repo: "r1", status: .live, active: T0 + 100)
        #expect(try s.archivedProjects(repoId: "r1").map(\.id) == ["new", "old"])
        #expect(try s.archivedProjects(repoId: "r2").map(\.id) == ["other"])
        #expect(try s.archivedProjects(repoId: nil).map(\.id) == ["new", "other", "old"])
        #expect(try s.archivedProjects(repoId: "nope").isEmpty)
    }

    @Test func setPlanPathSetsAndClears() throws {
        let s = try baseStore()
        try s.setPlanPath(id: "p1", "docs/plan.md")
        #expect(try s.project(id: "p1")?.planPath == "docs/plan.md")
        try s.setPlanPath(id: "p1", nil)
        #expect(try s.project(id: "p1")?.planPath == nil)
    }
}
