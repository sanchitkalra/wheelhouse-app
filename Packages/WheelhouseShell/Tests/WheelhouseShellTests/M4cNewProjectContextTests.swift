import Testing
import Foundation
import WheelhouseCore
import WheelhouseAgents
@testable import WheelhouseShell

/// M4c C1(f): the New project sheet skips the repo step when a repo is known from context; C2(a): Archive confirmation state.
@MainActor
struct M4cNewProjectContextTests {
    func todo(_ e: ShellEnv, _ text: String, repo: String?) throws -> String {
        let t = try e.store.addTodo(text: text, repoId: repo, id: "td-\(UUID().uuidString)", now: e.t0)
        e.model.refresh()
        return t.id
    }

    @Test func selectedProjectsRepoSkipsToNameWithRepoLine() async throws {
        let e = try ShellEnv()                                   // p1 selected (repo pay)  == ⌘N with a selected project
        e.model.newProject()
        let s = try #require(e.model.newProjectSheet)
        #expect(s.step == .repo && !s.showsRepoLine)             // nothing resolved until the sheet appears
        await s.begin()
        #expect(s.step == .name && s.showsRepoLine && s.repo?.path == "/code/pay" && s.repoError == nil && !s.resolvingContext)
    }
    @Test func todoRepoTagWinsOverSelectedProject() async throws {
        let e = try ShellEnv()
        e.model.startTodoAsProject(try todo(e, "Web thing", repo: "r2"))
        let s = try #require(e.model.newProjectSheet)
        await s.begin()
        #expect(s.step == .name && s.showsRepoLine && s.repo?.path == "/code/web" && s.name == "Web thing")
    }
    @Test func untaggedTodoFallsBackToSelectedProjectsRepo() async throws {
        let e = try ShellEnv()
        e.model.select(projectID: "p3")
        e.model.startTodoAsProject(try todo(e, "Plain", repo: nil))
        let s = try #require(e.model.newProjectSheet)
        await s.begin()
        #expect(s.step == .name && s.repo?.path == "/code/web")
    }
    @Test func prefillPathWithAKnownRepo() async throws {
        let e = try ShellEnv()
        e.model.openNewProjectSheet(prefill: NewProjectPrefill(name: "N", repoPath: "/code/web"), repoPath: "/code/web")
        let s = try #require(e.model.newProjectSheet)
        await s.begin()
        #expect(s.step == .name && s.showsRepoLine && s.repo?.path == "/code/web" && s.name == "N")
    }
    @Test func prefillPathOfAnUnknownButValidRepoAlsoSkips() async throws {
        let e = try ShellEnv()
        e.git.repos["/elsewhere/api"] = RepoInfo(path: "/elsewhere/api", name: "api", currentBranch: "main", defaultBranch: "main")
        e.model.openNewProjectSheet(prefill: NewProjectPrefill(name: "N", repoPath: "/elsewhere/api"), repoPath: "/elsewhere/api")
        let s = try #require(e.model.newProjectSheet)
        await s.begin()
        #expect(s.step == .name && s.repo?.path == "/elsewhere/api" && s.showsRepoLine)
    }

    @Test func changeReturnsToRepoStepKeepingTheChoiceAndHidingTheLine() async throws {
        let e = try ShellEnv()
        e.model.newProject()
        let s = try #require(e.model.newProjectSheet)
        await s.begin()
        s.back()                                                  // the "Change" link
        #expect(s.step == .repo && !s.showsRepoLine)
        await s.loadChoices()
        #expect(s.repoChoices.map(\.path) == ["/code/pay", "/code/web"] && s.repo?.path == "/code/pay")
        s.moveHighlight(1); await s.chooseHighlighted()
        #expect(s.repo?.path == "/code/web" && s.step == .name)
        #expect(s.showsRepoLine)                                  // still a context sheet: the line is back (Change stays available)
    }
    @Test func secondBeginWhileOnNameIsANoOp() async throws {
        let e = try ShellEnv()
        e.model.newProject()
        let s = try #require(e.model.newProjectSheet)
        await s.begin(); await s.begin()
        #expect(s.step == .name)
    }

    @Test func unresolvableContextRepoStaysOnRepoStepWithTheError() async throws {
        let e = try ShellEnv()
        e.git.repos["/code/pay"] = nil                            // p1's repo vanished
        e.model.newProject()
        let s = try #require(e.model.newProjectSheet)
        await s.begin()
        #expect(s.step == .repo && !s.showsRepoLine && s.repoError == .notAGitRepo(path: "/code/pay") && !s.resolvingContext)
    }
    @Test func gitFailureDuringContextResolveStaysOnRepoStep() async throws {
        let e = try ShellEnv()
        e.git.failNext = .repoMissing(path: "/code/pay")
        e.model.newProject()
        let s = try #require(e.model.newProjectSheet)
        await s.begin()
        #expect(s.step == .repo && s.repoError == .repoMissing(path: "/code/pay"))
    }

    @Test func noContextStartsOnRepoStepAndBeginIsANoOp() async throws {
        let e = try ShellEnv()
        e.model.selectedProjectID = nil
        #expect(e.model.shownProject == nil)
        e.model.newProject()
        let s = try #require(e.model.newProjectSheet)
        await s.begin()
        #expect(s.step == .repo && !s.showsRepoLine && s.repoError == nil)
    }
    @Test func noContextNoReposAtAllStartsOnRepoStepEmpty() async throws {
        let e = try ShellEnv()
        e.model.selectedProjectID = nil
        for r in ["r1", "r2"] { e.git.repos[e.model.snapshot.groups.first { $0.id == r }?.repo.path ?? ""] = nil }
        e.model.newProject()
        let s = try #require(e.model.newProjectSheet)
        await s.begin(); await s.loadChoices()
        #expect(s.step == .repo && s.repoChoices.isEmpty && s.repo == nil && !s.canAdvance)
    }

    // MARK: archive confirmation (the one ConfirmSheet state that lives on ShellModel)
    @Test func archiveWithoutOpenSessionsDoesNotAsk() throws {
        let e = try ShellEnv()
        e.model.archiveProject(id: "p2")
        #expect(e.model.archiveConfirm == nil)
        #expect(try e.project("p2").status == .archived)
    }
    @Test func archiveWithOpenSessionsAsksAndCancelLeavesEverythingLive() throws {
        let e = try ShellEnv()
        let sid = try #require(e.manager.newSession(projectId: "p2", agent: .other))
        e.model.archiveProject(id: "p2")
        #expect(e.model.archiveConfirm == ArchiveConfirm(projectID: "p2", name: "Two", openCount: 1))
        e.model.archiveConfirm = nil                              // Cancel
        #expect(try e.project("p2").status == .live && e.manager.sessions[sid]?.endedAt == nil && e.backend.released.isEmpty)
    }
}
