import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseShell

/// docs/contracts/m4.md sections 4 (NewProjectModel), 7 (copy), 8 (flow).
@MainActor
struct NewProjectContractTests {
    func sheet(_ e: ShellEnv) throws -> NewProjectModel {
        e.model.newProject()
        return try #require(e.model.newProjectSheet)
    }
    /// The view calls loadChoices() on appear; tests that look at the repo cards do the same.
    func loadedSheet(_ e: ShellEnv) async throws -> NewProjectModel {
        let s = try sheet(e); await s.loadChoices(); return s
    }
    /// Repo (preselected) -> Name -> Worktree.
    func toName(_ s: NewProjectModel) async { _ = await s.advance() }
    func toWorktree(_ s: NewProjectModel, name: String = "Bio-KYC retry flow") async {
        _ = await s.advance()
        s.name = name
        _ = await s.advance()
    }

    @Test func stepsAdvanceRepoNameWorktree() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        #expect(s.step == .repo && s.canAdvance)          // the shown project's repo is preselected
        #expect(await s.advance() == nil && s.step == .name)
        s.name = "Bio-KYC retry flow"
        #expect(await s.advance() == nil && s.step == .worktree)
        s.back(); #expect(s.step == .name)
        s.back(); #expect(s.step == .repo)
        s.back(); #expect(s.step == .repo)                // no step before repo
    }

    @Test func blankNameBlocksAdvanceWithCopy() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        await toName(s)
        #expect(!s.canAdvance)
        s.name = "   "
        #expect(!s.canAdvance)
        #expect(await s.advance() == nil && s.step == .name)
        #expect(s.nameError == "Give the project a name.")
    }

    @Test func nameLengthBoundary() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        await toName(s)
        s.name = String(repeating: "a", count: 80)
        #expect(s.canAdvance && s.nameError == nil)
        s.name = String(repeating: "a", count: 81)
        #expect(!s.canAdvance && s.nameError == "Keep the name under 80 characters.")
        #expect(await s.advance() == nil && s.step == .name)
    }

    @Test func derivedBranchAndPathFollowNameUntilEdited() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        s.name = "Bio-KYC retry flow"
        #expect(s.derivedBranch == WorktreeNaming.branch(forName: "Bio-KYC retry flow"))
        #expect(s.derivedBranch == "bio-kyc-retry-flow")
        #expect(s.branch == "bio-kyc-retry-flow")
        #expect(s.derivedPath == WorktreeNaming.worktreePath(repoPath: "/code/pay", slug: "bio-kyc-retry-flow"))
        #expect(s.worktreePath == "/code/pay-bio-kyc-retry-flow")
        s.name = "Other thing"
        #expect(s.branch == "other-thing" && s.worktreePath == "/code/pay-other-thing")
    }

    @Test func editedBranchNoLongerRederives() throws {
        let e = try ShellEnv(); let s = try sheet(e)
        s.name = "First"
        s.branch = "kyc-retry-backoff"
        s.name = "Second"
        #expect(s.branch == "kyc-retry-backoff" && s.derivedBranch == "second")
        #expect(s.worktreePath == "/code/pay-second")   // the path was not edited: still derives
        s.worktreePath = "/elsewhere/x"
        s.name = "Third"
        #expect(s.worktreePath == "/elsewhere/x")
    }

    @Test func preselectsShownProjectRepoElseMostRecent() throws {
        let e = try ShellEnv()
        e.model.select(projectID: "p3")
        #expect(try sheet(e).repo?.path == "/code/web")
        e.model.newProjectSheet = nil
        e.model.select(projectID: "p1")
        #expect(try sheet(e).repo?.path == "/code/pay")
        #expect(try sheet(e).knownRepos.map(\.id).sorted() == ["r1", "r2"])
    }

    @Test func chooseFolderNotARepoShowsInlineErrorAndKeepsSelection() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        let before = s.repo
        e.picker.url = URL(fileURLWithPath: "/tmp/not-a-repo")
        await s.chooseFolder()
        #expect(s.repoError == .notAGitRepo(path: "/tmp/not-a-repo"))
        #expect(s.repoError?.message == "/tmp/not-a-repo isn't inside a Git repository.")
        #expect(s.repo == before)
    }

    @Test func chooseFolderCancelledChangesNothing() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        let before = s.repo
        e.picker.url = nil
        await s.chooseFolder()
        #expect(s.repo == before && s.repoError == nil)
    }

    @Test func chooseFolderKnownRepoSelectsExisting() async throws {
        let e = try ShellEnv(); let s = try await loadedSheet(e)
        #expect(s.repoChoices.count == 2)
        e.picker.url = URL(fileURLWithPath: "/code/web")
        await s.chooseFolder()
        #expect(s.repo?.path == "/code/web" && s.knownRepos.count == 2)
        #expect(s.repoChoices.count == 2)   // deduped: no extra row
    }

    @Test func chooseFolderNewRepoIsNotWrittenUntilCreate() async throws {
        let e = try ShellEnv(); let s = try await loadedSheet(e)
        e.git.repos["/code/new"] = RepoInfo(path: "/code/new", name: "new", currentBranch: "main", defaultBranch: "main")
        e.picker.url = URL(fileURLWithPath: "/code/new")
        await s.chooseFolder()
        #expect(s.repo?.path == "/code/new" && s.repoChoices.count == 3)
        #expect(try e.store.repo(path: "/code/new") == nil)
        await toWorktree(s)
        let p = try #require(await s.advance())
        #expect(try e.store.repo(path: "/code/new")?.id == p.repoId)
    }

    @Test func choosingKnownRepoSwitchesDefaultsPath() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        s.name = "Thing"
        await s.choose(known: try #require(try e.store.repo(id: "r2")))
        #expect(s.repo?.path == "/code/web" && s.worktreePath == "/code/web-thing")
    }

    @Test func worktreeStepLoadsBranchesAndDefaultBase() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        await toWorktree(s)
        #expect(s.step == .worktree && s.branches == ["main", "b1", "b2"] && s.baseBranch == "main")
        #expect(s.conflicts.isEmpty && s.canAdvance)
    }

    @Test func repoStepGitFailureStaysOnStepWithTypedError() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        e.git.failNext = .repoMissing(path: "/code/pay")
        #expect(await s.advance() == nil && s.step == .repo)
        #expect(s.repoError?.message == "/code/pay doesn't exist anymore.")
    }

    @Test func preflightConflictsDisableCreate() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        e.git.branches["/code/pay"] = ["main", "bio-kyc-retry-flow"]
        e.git.existingPaths = ["/code/pay-bio-kyc-retry-flow"]
        await toWorktree(s)
        #expect(Set(s.conflicts.map(\.message)) == ["A branch named \"bio-kyc-retry-flow\" already exists.",
                                                    "/code/pay-bio-kyc-retry-flow already exists. Pick another folder name."])
        #expect(!s.canAdvance)
        #expect(await s.advance() == nil)                          // blocked
        #expect(e.git.calls.isEmpty && s.step == .worktree)
    }

    @Test func suggestionButtonSwapsBranchAndClearsConflict() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        e.git.branches["/code/pay"] = ["main", "bio-kyc-retry-flow"]
        await toWorktree(s)
        let c = try #require(s.conflicts.first)
        #expect(c == .branchExists("bio-kyc-retry-flow") && c.suggestion == "bio-kyc-retry-flow-2")
        s.applySuggestion(for: c)
        #expect(s.branch == "bio-kyc-retry-flow-2")
        await e.until { s.conflicts.isEmpty }
        await s.refreshPreflight()
        #expect(s.conflicts.isEmpty && s.canAdvance)
    }

    @Test func pathSuggestionSwapsFolder() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        e.git.existingPaths = ["/code/pay-thing"]
        await toWorktree(s, name: "Thing")
        let c = try #require(s.conflicts.first)
        #expect(c == .pathExists("/code/pay-thing"))
        s.applySuggestion(for: c)
        #expect(s.worktreePath == "/code/pay-thing-2")
        await s.refreshPreflight()
        #expect(s.conflicts.isEmpty)
    }

    @Test func suggestionForOtherErrorsIsIgnored() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        s.name = "Thing"
        let (b, p) = (s.branch, s.worktreePath)
        s.applySuggestion(for: .emptyRepo)
        #expect(s.branch == b && s.worktreePath == p)
    }

    @Test func createSelectsNewProjectAndClosesSheet() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        await toWorktree(s)
        let p = try #require(await s.advance())
        #expect(p.name == "Bio-KYC retry flow" && p.branch == "bio-kyc-retry-flow" && p.worktreePath == "/code/pay-bio-kyc-retry-flow" && p.repoId == "r1")
        #expect(e.git.calls == ["create bio-kyc-retry-flow /code/pay-bio-kyc-retry-flow"])
        e.model.finishNewProject(p)
        #expect(e.model.newProjectSheet == nil && e.model.selectedProjectID == p.id && e.model.selectedTab == .project)
        #expect(e.model.snapshot.groups.flatMap(\.live).contains { $0.id == p.id })
        #expect(try e.store.openSessions(projectId: p.id).isEmpty)   // nothing auto-started
    }

    @Test func createUsesEditedBranchAndPath() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        await toWorktree(s)
        s.branch = "kyc-retry-backoff"; s.worktreePath = "/code/payments-service-kyc-retry"
        let p = try #require(await s.advance())
        #expect(p.branch == "kyc-retry-backoff" && p.worktreePath == "/code/payments-service-kyc-retry")
    }

    @Test func createFailureShowsGitMessageAndKeepsSheetAndCreatesNothing() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        await toWorktree(s)
        e.git.failNext = .gitFailed(stderr: "fatal: disk on fire\nsecond line")
        #expect(await s.advance() == nil)
        #expect(s.error == .gitFailed(stderr: "fatal: disk on fire\nsecond line"))
        #expect(s.error?.message == "Git failed: fatal: disk on fire")
        #expect(e.model.newProjectSheet === s && s.step == .worktree)
        #expect(e.git.calls.isEmpty)
        #expect(e.model.snapshot.groups.flatMap(\.live).count == 3)
        #expect(!s.isBusy)
    }

    @Test func createRaceBecomesConflictNotCrash() async throws {
        let e = try ShellEnv(); let s = try sheet(e)
        await toWorktree(s)
        e.git.branches["/code/pay", default: []].append("bio-kyc-retry-flow")   // taken after preflight
        #expect(await s.advance() == nil)
        #expect(s.conflicts.contains(.branchExists("bio-kyc-retry-flow")) && !s.canAdvance)
        #expect(e.model.snapshot.groups.flatMap(\.live).count == 3)
    }

    @Test func savedFailedShowsPathCopy() {
        #expect(ShellModel.message(ProjectError.savedFailed(worktreePath: "/code/pay-x"))
                == "The worktree was created at /code/pay-x but the project couldn't be saved. Delete the folder or try again.")
    }

    // MARK: exact error copy (section 7)
    @Test func gitErrorCopyIsExact() {
        #expect(GitWorktreeError.repoMissing(path: "/p").message == "/p doesn't exist anymore.")
        #expect(GitWorktreeError.notAGitRepo(path: "/p").message == "/p isn't inside a Git repository.")
        #expect(GitWorktreeError.emptyRepo.message == "This repository has no commits yet. Make an initial commit first.")
        #expect(GitWorktreeError.invalidBranchName("a b").message == "\"a b\" isn't a valid branch name.")
        #expect(GitWorktreeError.baseBranchMissing("dev").message == "Base branch \"dev\" doesn't exist.")
        #expect(GitWorktreeError.branchExists("x").message == "A branch named \"x\" already exists.")
        #expect(GitWorktreeError.branchCheckedOut(branch: "x", path: "/w").message == "Branch \"x\" is already checked out at /w.")
        #expect(GitWorktreeError.pathExists("/w").message == "/w already exists. Pick another folder name.")
        #expect(GitWorktreeError.pathNotWritable("/par").message == "Can't write to /par. Pick another location.")
        #expect(GitWorktreeError.dirtyTree(path: "/w").message == "/w has uncommitted changes. Commit or stash them first.")
        #expect(GitWorktreeError.gitNotFound.message == "Git isn't installed. Run xcode-select --install, then try again.")
        #expect(GitWorktreeError.gitFailed(stderr: "first\nsecond").message == "Git failed: first")
    }

    @Test func prAndEmptyStateCopyIsExact() {
        #expect(ProjectFormat.prUnavailable(.ghNotInstalled) == "GitHub CLI not found")
        #expect(ProjectFormat.prUnavailable(.notSignedIn) == "Not signed in. Run gh auth login")
        #expect(ProjectFormat.prUnavailable(.noGitHubRemote) == "No GitHub remote")
        #expect(ProjectFormat.prUnavailable(.failed) == "Couldn't load pull requests")
    }
}
