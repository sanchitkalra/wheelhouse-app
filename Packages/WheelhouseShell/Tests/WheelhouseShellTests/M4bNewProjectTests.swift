import Testing
import Foundation
import WheelhouseCore
import WheelhouseAgents
@testable import WheelhouseShell

/// docs/contracts/m4b.md: new-project repo step (cards, keyboard), linked-worktree folding, start-as-project from a todo.
@MainActor
struct M4bNewProjectTests {
    func loaded(_ e: ShellEnv) async throws -> NewProjectModel {
        e.model.newProject()
        let s = try #require(e.model.newProjectSheet)
        await s.loadChoices()
        return s
    }
    func addTodo(_ e: ShellEnv, _ text: String, repo: String? = nil) throws -> String {
        let t = try e.store.addTodo(text: text, repoId: repo, id: "td-\(UUID().uuidString)", now: e.t0)
        e.model.refresh()
        return t.id
    }

    // MARK: repo cards
    @Test func choicesAreMainCheckoutsSortedByRecencyWithCardFields() async throws {
        let e = try ShellEnv(); let s = try await loaded(e)
        #expect(s.repoChoices.map(\.path) == ["/code/pay", "/code/web"])      // p1 (t0+30) is newer than p3 (t0+10)
        let pay = s.repoChoices[0]
        #expect(pay.name == "pay" && pay.currentBranch == "main" && pay.worktreeCount == 1 && pay.knownRepoId == "r1")
        #expect(!s.isLoadingChoices)
    }

    @Test func linkedWorktreeFoldsIntoMainRepoAndMainCardIsSelected() async throws {
        let e = try ShellEnv()
        try e.store.addRepo(path: "/code/pay-b1", name: "pay-b1", now: e.t0 + 2)       // a repo row that is really a linked worktree
        e.git.linkedWorktrees["/code/pay-b1"] = "/code/pay"
        e.model.select(projectID: "p3"); e.model.newProject()
        let s = try #require(e.model.newProjectSheet)
        await s.loadChoices()
        #expect(s.repoChoices.map(\.path) == ["/code/pay", "/code/web"])               // listed once, never as its own card
        #expect(s.repoChoices.first?.worktreeCount == 2)
        let linked = try #require(try e.store.repo(path: "/code/pay-b1"))
        await s.choose(known: linked)
        #expect(s.repo?.path == "/code/pay")                                             // the main repo's card is the selected one
        let card = try #require(s.repoChoices.first { $0.path == "/code/pay" })
        #expect(s.isSelected(card) && s.repoChoices.count == 2)
    }

    @Test func pickingALinkedWorktreeFolderSelectsMainCardWithoutNewRow() async throws {
        let e = try ShellEnv(); let s = try await loaded(e)
        e.git.linkedWorktrees["/elsewhere/pay-wt"] = "/code/web"
        e.picker.url = URL(fileURLWithPath: "/elsewhere/pay-wt")
        await s.chooseFolder()
        #expect(s.repo?.path == "/code/web" && s.repoChoices.count == 2 && s.repoError == nil)
    }

    @Test func vanishedPreselectedRepoIsDroppedQuietly() async throws {
        let e = try ShellEnv()
        e.git.repos["/code/pay"] = nil
        let s = try await loaded(e)
        #expect(s.repo == nil && !s.canAdvance && s.repoError == nil)
        #expect(s.repoChoices.map(\.path) == ["/code/web"])
    }

    // MARK: keyboard model
    @Test func highlightStartsOnSelectedCardAndClampsAtBothEnds() async throws {
        let e = try ShellEnv(); let s = try await loaded(e)
        #expect(s.highlighted == 0 && s.selectedIndex == 0)
        s.moveHighlight(1); #expect(s.highlighted == 1)
        s.moveHighlight(1); #expect(s.highlighted == 2)           // the "Choose folder…" row
        s.moveHighlight(1); #expect(s.highlighted == 2)           // clamp at the end
        s.moveHighlight(-9); #expect(s.highlighted == 0)          // clamp at the start
        s.moveHighlight(-1); #expect(s.highlighted == 0)
    }

    @Test func typingFiltersByNameOrPathCaseInsensitiveAndResetsHighlight() async throws {
        let e = try ShellEnv(); let s = try await loaded(e)
        s.moveHighlight(1)
        s.repoQuery = "  WEB "
        #expect(s.filteredChoices.map(\.path) == ["/code/web"] && s.highlighted == 0)
        s.repoQuery = "/code/pa"
        #expect(s.filteredChoices.map(\.path) == ["/code/pay"])
        s.repoQuery = "zzz"
        #expect(s.filteredChoices.isEmpty && s.highlighted == 0)
        s.moveHighlight(1); #expect(s.highlighted == 0)           // only the folder row remains
        s.repoQuery = ""
        #expect(s.filteredChoices.count == 2)
    }

    @Test func chooseHighlightedSelectsTheCardAndAdvancesToName() async throws {
        let e = try ShellEnv(); let s = try await loaded(e)
        s.moveHighlight(1)
        await s.chooseHighlighted()
        #expect(s.repo?.path == "/code/web" && s.step == .name && s.repoError == nil)
        #expect(s.branches == ["main", "b3"])                      // loaded on advance
        #expect(s.worktreePath == WorktreeNaming.worktreePath(repoPath: "/code/web", slug: WorktreeNaming.slug(s.name)))
    }

    @Test func chooseHighlightedOnFilteredListUsesTheFilteredRow() async throws {
        let e = try ShellEnv(); let s = try await loaded(e)
        s.repoQuery = "web"
        await s.chooseHighlighted()
        #expect(s.repo?.path == "/code/web" && s.step == .name)
    }

    @Test func chooseHighlightedGitFailureStaysOnRepoStepWithError() async throws {
        let e = try ShellEnv(); let s = try await loaded(e)
        e.git.failNext = .repoMissing(path: "/code/pay")
        await s.chooseHighlighted()
        #expect(s.step == .repo && s.repoError == .repoMissing(path: "/code/pay"))
    }

    @Test func chooseFolderRowOpensThePickerAndDoesNotAdvance() async throws {
        let e = try ShellEnv(); let s = try await loaded(e)
        s.moveHighlight(5)
        #expect(s.highlighted == s.filteredChoices.count)
        e.picker.url = nil
        await s.chooseHighlighted()
        #expect(e.picker.messages == ["Choose a Git repository"] && s.step == .repo && s.repo?.path == "/code/pay")
        e.picker.url = URL(fileURLWithPath: "/code/web")
        await s.chooseHighlighted()
        #expect(s.repo?.path == "/code/web" && e.picker.messages.count == 2)
    }

    // MARK: start as project
    @Test func prefillUsesTodoRepoTagElseShownProjectRepo() throws {
        let e = try ShellEnv()
        let tagged = try addTodo(e, "Ship the web thing", repo: "r2"), plain = try addTodo(e, "Pay thing")
        e.model.startTodoAsProject(tagged)
        var s = try #require(e.model.newProjectSheet)
        #expect(s.prefill == NewProjectPrefill(name: "Ship the web thing", repoPath: "/code/web", todoID: tagged, firstPrompt: "Ship the web thing"))
        #expect(s.repo?.path == "/code/web" && s.name == "Ship the web thing" && s.step == .repo)
        #expect(s.branch == WorktreeNaming.branch(forName: "Ship the web thing"))
        e.model.newProjectSheet = nil
        e.model.startTodoAsProject(plain)
        s = try #require(e.model.newProjectSheet)
        #expect(s.prefill?.repoPath == "/code/pay" && s.repo?.path == "/code/pay")   // shown project is p1 (repo pay)
    }

    @Test func longTodoNameIsShortenedTo60ButFullTextIsTheFirstPrompt() throws {
        let e = try ShellEnv()
        let exactly60 = String(repeating: "a", count: 60), long = String(repeating: "word ", count: 30).trimmingCharacters(in: .whitespaces)
        e.model.startTodoAsProject(try addTodo(e, exactly60))
        #expect(e.model.newProjectSheet?.name == exactly60)
        e.model.newProjectSheet = nil
        e.model.startTodoAsProject(try addTodo(e, long))
        let s = try #require(e.model.newProjectSheet)
        #expect(s.name.count <= 60 && s.name.hasSuffix("…") && long.hasPrefix(String(s.name.dropLast())))
        #expect(s.firstPrompt == long && s.prefill?.firstPrompt == long)
        e.model.newProjectSheet = nil
        e.model.startTodoAsProject(try addTodo(e, "  multi\n line   todo "))
        #expect(e.model.newProjectSheet?.name == "multi line todo")
    }

    @Test func startTodoAsProjectIgnoresUnknownTodoAndAnOpenSheet() throws {
        let e = try ShellEnv()
        e.model.startTodoAsProject("nope"); #expect(e.model.newProjectSheet == nil)
        e.model.newProject()
        let first = e.model.newProjectSheet
        e.model.startTodoAsProject(try addTodo(e, "x"))
        #expect(e.model.newProjectSheet === first)
    }

    @Test func nothingStartsWithoutTheCheckboxAndTodoIsLinkedAndStaysOpen() async throws {
        let e = try ShellEnv()
        e.model.installedAgents = [.claude: "/bin/claude"]
        let id = try addTodo(e, "Do the thing", repo: "r1")
        e.model.startTodoAsProject(id)
        let s = try #require(e.model.newProjectSheet)
        #expect(!s.startWithTodo && s.startSession == nil && !s.bypass)          // off by default, bypass never preselected
        _ = await s.advance(); _ = await s.advance()
        let p = try #require(await s.advance())
        e.model.finishNewProject(p)
        let t = try #require(try e.store.todos(projectId: p.id).first)
        #expect(t.id == id && t.doneAt == nil && t.text == "Do the thing")      // linked, still open
        #expect(e.backend.started.isEmpty)
        #expect(try e.store.openSessions(projectId: p.id).isEmpty)
        #expect(e.model.selectedProjectID == p.id)
    }

    @Test func tickedCheckboxStartsSessionWithPromptAsTrailingArgvForClaude() async throws {
        let e = try ShellEnv(); let fb = FakeBackend()
        e.model.attach(manager: SessionManager(store: e.store, backend: fb, socketPath: "/tmp/h.sock",
                                               adapter: { _ in ClaudeCodeAdapter(environment: [:]) as AgentAdapter }, now: { e.t0 + 500 }, newID: { "ns" }))
        e.model.installedAgents = [.claude: "/bin/claude", .codex: "/bin/codex"]
        e.model.startTodoAsProject(try addTodo(e, "Fix it", repo: "r1"))
        let s = try #require(e.model.newProjectSheet)
        #expect(s.agent == .claude)
        s.startWithTodo = true
        #expect(s.startSession?.agent == .claude && s.startSession?.mode == .normal)
        _ = await s.advance(); _ = await s.advance()
        e.model.finishNewProject(try #require(await s.advance()))
        #expect(fb.started.map(\.launch.command) == ["claude 'Fix it'"])
    }

    @Test func bypassChoiceHonouredForSupportingAgentAndShowsInLaunch() async throws {
        let e = try ShellEnv(); let fb = FakeBackend()
        e.model.attach(manager: SessionManager(store: e.store, backend: fb, socketPath: "/tmp/h.sock",
                                               adapter: { _ in ClaudeCodeAdapter(environment: [:]) as AgentAdapter }, now: { e.t0 + 500 }, newID: { "ns" }))
        e.model.installedAgents = [.claude: "/bin/claude"]
        e.model.startTodoAsProject(try addTodo(e, "-rf style prompt", repo: "r1"))
        let s = try #require(e.model.newProjectSheet)
        s.startWithTodo = true; s.bypass = true
        #expect(s.startSession?.mode == .bypassPermissions)
        _ = await s.advance(); _ = await s.advance()
        e.model.finishNewProject(try #require(await s.advance()))
        #expect(fb.started.map(\.launch.command) == ["claude --dangerously-skip-permissions -- '-rf style prompt'"])
    }

    @Test func tickedCheckboxWithNoInstalledAgentStartsNothing() throws {
        let e = try ShellEnv()                                   // installedAgents == nil: picker has no agents
        e.model.startTodoAsProject(try addTodo(e, "x"))
        let s = try #require(e.model.newProjectSheet)
        s.startWithTodo = true
        #expect(s.agent == nil && s.startSession == nil)
    }
}
