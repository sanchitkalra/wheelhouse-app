import Testing
import Foundation
import SQLite3
import WheelhouseCore
import WheelhouseAgents
@testable import WheelhouseShell

/// M4c C1: ShellModel.runTodo / runTodo(in:) / newProject(forDraft:) and the agent-picker prompt. Fakes only: no agent, no git, no network.
@MainActor
struct M4cRunTodoTests {
    @discardableResult
    func todo(_ e: ShellEnv, _ text: String, repo: String? = nil, project: String? = nil, id: String = "td-\(UUID().uuidString)") throws -> String {
        let t = try e.store.addTodo(text: text, repoId: repo, projectId: project, id: id, now: e.t0)
        e.model.refresh()
        return t.id
    }
    /// ShellEnv with a real Claude adapter behind a recording backend (nothing is executed).
    func claudeEnv() throws -> (ShellEnv, FakeBackend) {
        let e = try ShellEnv(); let fb = FakeBackend()
        e.model.attach(manager: SessionManager(store: e.store, backend: fb, socketPath: "/tmp/h.sock",
                                               adapter: { _ in ClaudeCodeAdapter(environment: [:]) as AgentAdapter }, now: { e.t0 + 500 }, newID: { UUID().uuidString }))
        e.model.installedAgents = [.claude: "/bin/claude", .codex: "/bin/codex"]
        return (e, fb)
    }

    // MARK: linked to a live project
    @Test func linkedLiveProjectIsSelectedAndPickerOpensWithTodoTextNothingStarts() throws {
        let e = try ShellEnv()
        let id = try todo(e, "Fix the ledger", project: "p3")
        e.model.runTodo(id)
        #expect(e.model.selectedProjectID == "p3" && e.model.center.selected == .project)
        #expect(e.model.agentPickerOpen && e.model.agentPickerPrompt == "Fix the ledger")
        #expect(e.model.runPickerTodoID == nil && e.backend.started.isEmpty)
        #expect(try e.store.openSessions(projectId: "p3").isEmpty)
    }
    @Test func promptIsClearedWhenThePickerCloses() throws {
        let e = try ShellEnv()
        e.model.runTodo(try todo(e, "x", project: "p2"))
        e.model.agentPickerOpen = false
        #expect(e.model.agentPickerPrompt == nil)
        e.model.openAgentPicker()                                    // the plain ⌘T picker never inherits a stale prompt
        #expect(e.model.agentPickerOpen && e.model.agentPickerPrompt == nil)
    }
    @Test func chooseAgentPassesPromptToClaudeLaunchAndNeverDefaultsToBypass() throws {
        let (e, fb) = try claudeEnv()
        e.model.runTodo(try todo(e, "Fix it", project: "p1"))
        e.model.chooseAgent(.claude, bypass: false)
        #expect(fb.started.map(\.launch.command) == ["claude 'Fix it'"])
        #expect(!e.model.agentPickerOpen && e.model.agentPickerPrompt == nil)
        #expect(e.model.manager?.bypass.isEmpty == true)
    }
    @Test func bypassOnlyWhenExplicitlyChosenAndPromptStillPasses() throws {
        let (e, fb) = try claudeEnv()
        e.model.runTodo(try todo(e, "Do it", project: "p1"))
        e.model.chooseAgent(.claude, bypass: true)
        #expect(fb.started.map(\.launch.command) == ["claude --dangerously-skip-permissions 'Do it'"])
    }
    @Test func promptArgvForClaudeIsTheTrailingArgumentVerbatim() throws {
        let (e, fb) = try claudeEnv()
        e.model.runTodo(try todo(e, "it's \"quoted\" $HOME", project: "p1"))
        e.model.chooseAgent(.claude, bypass: false)
        #expect(fb.started.first?.launch.command == #"claude 'it'\''s "quoted" $HOME'"#)
    }
    @Test func startSessionWithoutPromptMatchesOldBehaviour() throws {
        let (e, fb) = try claudeEnv()
        e.model.startSession(agent: .claude)
        e.model.startSession(agent: .claude, mode: .normal, prompt: nil)
        #expect(fb.started.map(\.launch.command) == ["claude", "claude"])
    }
    @Test func runTodoOnUnknownTodoIsANoOp() throws {
        let e = try ShellEnv()
        e.model.runTodo("nope")
        #expect(!e.model.agentPickerOpen && e.model.runPickerTodoID == nil && e.model.selectedProjectID == "p1")
    }
    @Test func pickerWontOpenWhileTheNewProjectSheetIsUp() throws {
        let e = try ShellEnv()
        let id = try todo(e, "x", project: "p2")
        e.model.newProject()
        e.model.runTodo(id)
        #expect(!e.model.agentPickerOpen && e.model.agentPickerPrompt == nil)
    }

    // MARK: unlinked
    @Test func unlinkedTodoAsksWhichProjectAndChangesNothingElse() throws {
        let e = try ShellEnv()
        let id = try todo(e, "loose", repo: "r2")
        e.model.runTodo(id)
        #expect(e.model.runPickerTodoID == id && !e.model.agentPickerOpen && e.model.selectedProjectID == "p1")
        #expect(try e.store.todos(projectId: "p1").isEmpty)
    }
    @Test func pickingAProjectLinksThenRunsTheLinkedFlow() throws {
        let e = try ShellEnv()
        let id = try todo(e, "loose", repo: "r1")
        e.model.runTodo(id)
        e.model.runTodo(id, in: "p3")
        let t = try #require(try e.store.todos(projectId: "p3").first)
        #expect(t.id == id && t.repoId == "r2" && t.doneAt == nil)       // linked, repo follows the project, stays open
        #expect(e.model.runPickerTodoID == nil && e.model.selectedProjectID == "p3")
        #expect(e.model.agentPickerOpen && e.model.agentPickerPrompt == "loose")
    }
    @Test func runInUnknownTodoStillClosesPopoverAndStartsNothing() throws {
        let e = try ShellEnv()
        e.model.runPickerTodoID = "gone"
        e.model.runTodo("gone", in: "p2")
        #expect(e.model.runPickerTodoID == nil && !e.model.agentPickerOpen)
    }
    @Test func newProjectFromRunPickerOpensPrefilledSheetAndLinksAfterCreation() async throws {
        let e = try ShellEnv()
        let id = try todo(e, "Brand new work", repo: "r2")
        e.model.runTodo(id)
        e.model.startTodoAsProject(id)                                  // "New project…" in the run picker
        #expect(e.model.runPickerTodoID == nil)
        let s = try #require(e.model.newProjectSheet)
        #expect(s.prefill == NewProjectPrefill(name: "Brand new work", repoPath: "/code/web", todoID: id, firstPrompt: "Brand new work"))
        #expect(s.name == "Brand new work" && !s.startWithTodo)
        await s.begin()
        #expect(s.step == .name)
        _ = await s.advance()
        let p = try #require(await s.advance())
        e.model.finishNewProject(p)
        let t = try #require(try e.store.todos(projectId: p.id).first)
        #expect(t.id == id && t.doneAt == nil && e.model.newProjectSheet == nil && e.backend.started.isEmpty)
    }
    @Test func newProjectInRepoUsesThatRepoOverTagAndSelection() throws {
        let e = try ShellEnv()
        let id = try todo(e, "w", repo: "r2")                            // tagged web, shown project is pay
        e.model.startTodoAsProject(id, repoID: "r1")
        #expect(e.model.newProjectSheet?.prefill?.repoPath == "/code/pay")
    }

    // MARK: archived / vanished
    @Test func archivedProjectResumesAndNeverStartsASession() async throws {
        let e = try ShellEnv()
        e.git.existingPaths = ["/code/pay-b2"]; e.setHealth(.ok, project: "p2")
        let id = try todo(e, "old work", project: "p2")
        e.model.archiveProject(id: "p2")
        #expect(try e.project("p2").status == .archived)
        e.model.runTodo(id)
        await e.until { (try? e.project("p2").status) == .live }
        #expect(try e.project("p2").status == .live)
        #expect(!e.model.agentPickerOpen && e.model.agentPickerPrompt == nil && e.model.runPickerTodoID == nil)
        #expect(e.backend.started.isEmpty)
        #expect(try e.store.openSessions(projectId: "p2").isEmpty)
    }

    @Test func todoLinkedToAVanishedProjectIsTreatedAsUnlinked() throws {
        let path = NSTemporaryDirectory() + "wheelhouse-m4c-\(UUID().uuidString).sqlite"
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + s) } }
        let store = try WheelhouseStore(path: path)
        try store.insert(Repo(id: "r", name: "r", path: "/code/r", createdAt: 1))
        try store.insert(Project(id: "p", repoId: "r", name: "P", createdAt: 1, lastActiveAt: 1))
        let t = try store.addTodo(text: "orphan", repoId: "r", projectId: "p", id: "orph", now: 1)
        let d = UserDefaults(suiteName: "wheelhouse.m4c.\(UUID().uuidString)") ?? .standard
        let model = ShellModel(defaults: d)
        model.attach(store: store, git: FakeGitWorktree(), pullRequests: FakePullRequestSource(result: .list([])), folderPicker: FakeFolderPicker())
        // Remove the project behind the store's back (FK off on a second connection).
        var h: OpaquePointer?
        #expect(sqlite3_open(path, &h) == SQLITE_OK)
        #expect(sqlite3_exec(h, "PRAGMA foreign_keys=OFF; DELETE FROM projects WHERE id='p';", nil, nil, nil) == SQLITE_OK)
        sqlite3_close(h)
        #expect(try store.project(id: "p") == nil)
        model.refresh()
        model.runTodo(t.id)
        #expect(model.runPickerTodoID == "orph" && !model.agentPickerOpen)
    }

    // MARK: draft from the add row ("New project…" chip)
    @Test func draftIsSavedAsATodoFirstThenSheetOpensPrefilledAndLinksAfterCreation() async throws {
        let e = try ShellEnv()
        e.model.newProject(forDraft: "  Ship search  ", repoID: "r2")
        let todo = try #require(e.model.snapshot.todos.first)
        #expect(todo.text == "Ship search" && todo.repoId == "r2" && todo.projectId == nil && todo.doneAt == nil)
        let s = try #require(e.model.newProjectSheet)
        #expect(s.prefill?.todoID == todo.id && s.prefill?.repoPath == "/code/web" && s.name == "Ship search")
        await s.begin(); _ = await s.advance()
        let p = try #require(await s.advance())
        e.model.finishNewProject(p)
        #expect(try e.store.todos(projectId: p.id).map(\.id) == [todo.id])
    }
    @Test func draftWithoutRepoUsesShownProjectRepo() throws {
        let e = try ShellEnv()
        e.model.newProject(forDraft: "d", repoID: nil)
        #expect(e.model.snapshot.todos.count == 1 && e.model.newProjectSheet?.prefill?.repoPath == "/code/pay")
    }
    @Test func emptyDraftJustOpensTheSheetAndSavesNoTodo() throws {
        let e = try ShellEnv()
        for blank in ["", "   \n "] {
            e.model.newProject(forDraft: blank, repoID: "r2")
            #expect(e.model.snapshot.todos.isEmpty && e.model.newProjectSheet != nil && e.model.newProjectSheet?.prefill == nil)
            e.model.newProjectSheet = nil
        }
        e.model.newProject(forDraft: "", repoID: "r2")
        #expect(e.model.newProjectSheet?.repo?.path == "/code/web")       // the chosen repo still carries over
    }
    @Test func draftIsIgnoredWhileTheSheetIsAlreadyOpen() throws {
        let e = try ShellEnv()
        e.model.newProject()
        e.model.newProject(forDraft: "should not be saved", repoID: nil)
        #expect(e.model.snapshot.todos.isEmpty)
    }
}
