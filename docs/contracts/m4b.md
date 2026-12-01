# M4b — review round (user decisions, 2026-11-22)

Source of truth for this round. Extends `docs/contracts/m4.md` (read it first). Schema v1 is unchanged. Guardrails: no `--force`, no destructive git, nothing written to `~/.claude`, tokens only, files < ~300 lines, a11y labels, rows stay 26px, no force-unwraps.

## Decisions (user)
- Worktrees stay as **sibling folders** of the repo (no change).
- New-project flow order is **Repo → Name → Worktree**. Repo list: **linked worktrees are never listed as repos** (they fold into their main repo, listed once). Keyboard navigable (search field auto-focused, ↑↓, ↩ choose, type-to-filter), **card rows** (not radios): name, path, current branch, "N worktrees" when >1, check on the selected row, visible focus ring. "Choose folder…" stays as a row.
- **Removing a session asks for confirmation.** **Empty sessions auto-discard on close** (see Definitions). One-time bulk **"Clear empty sessions"** action for existing ones (never automatic).
- Project view: **hide "Resume last"** when there is nothing to resume.
- Agent picker: **⌘↩ = start in bypass** (replaces ⌥↩); update hints, help text, a11y, tests.
- Todos: the **whole text visible, wrapping to multiple lines**; the add row has a **project chip** (default = selected project, changeable, or "No project"); rows show the **project name** (not the repo), **editable** (click or ⌥↩ on the chip → project menu); chip never clipped (wraps to a second line if needed).
- **Start as project** from a todo: hover ▶, right-click "Start as project", ⌘↩ on a selected todo → opens the new-project sheet prefilled (repo = todo's repo tag else selected project's repo; name from todo text, shortened ≤ 60 chars with the full text kept as the project's first todo link; branch/worktree from `WorktreeNaming`) + optional checkbox "Start a session with this todo as the first prompt" (agent + normal/bypass choice as in the picker; **off by default**; nothing starts without it). After creation the todo is **linked** to the new project (row shows "→ name") and stays open.
- **Archive**: visible "Archive" action on the project header, on sidebar project row right-click, and in the Go menu ("Archive Project", shortcut ⌃⌘A); archive works for any live project. The "Archive · N" row opens a proper **Archive view** in the main area (not a popover): auto-focused search field, ↑↓/↩ navigation, results grouped by repo, last-active date + session count per row, a "Resume project" button per row (↩ resumes the highlighted one), esc returns to the previous project. Empty/no-results states with exact copy: "No archived projects" / "No matches for “<q>”".
- **Rename fix**: the title poll must not depend on a cached agent id. Each tick re-reads session rows (cheap) before checking transcripts; add `log.notice` lines (category `sessions`) `title poll: running=<n> withId=<n> changed=<n>`.

## Definitions
- **Empty session**: no `session_events` row with kind `working` (never received a prompt) AND `title` still the default ("Claude Code N", "Codex N", "Pi N", "Fake agent N", "Session …"). Open sessions are never "empty-cleared" by the bulk action; on **close** of a running/open session that is empty → deleted instead of ended.
- **Remove session** = hard delete of the session, its `session_events`, its `pending_approvals`, and any child sessions (`parent_session_id`), in one transaction. Todos are untouched. Closing the terminal first if running.

## WheelhouseCore API (implementer A2 lands these FIRST as compiling stubs, then implements)
```swift
// Store
extension WheelhouseStore {
    public func deleteSession(id: String) throws                                   // transaction, see Definitions
    public func isEmptySession(id: String) throws -> Bool                          // see Definitions
    @discardableResult public func clearEmptySessions(projectId: String?) throws -> Int   // only ended+empty; nil = all projects; returns count
    public func setTodoProject(id: String, projectId: String?) throws              // re-link; keeps repo_id; projectId nil = unlink; repo_id follows the project's repo when linking
    public func archivedProjects(search: String) throws -> [ArchivedRow]           // grouped by the caller; search matches project name, repo name, branch (case-insensitive, trimmed; "" = all)
}
public struct ArchivedRow: Equatable, Sendable, Identifiable {
    public var id: String                  // project id
    public var repoId: String, repoName: String, name: String, branch: String?
    public var lastActiveAt: Int, sessionCount: Int
}
// Repo choices for the new-project flow
public struct RepoChoice: Equatable, Sendable, Identifiable {
    public var id: String                  // main checkout path (canonical)
    public var path: String, name: String
    public var currentBranch: String?
    public var worktreeCount: Int          // linked worktrees + the main one
    public var knownRepoId: String?        // the Repo row for this main checkout if one exists
}
extension ProjectService {
    /// Known repos resolved to their MAIN checkout, de-duplicated: a repo row whose path is a linked worktree of another repo is folded into that main repo (listed once). Rows that no longer resolve (missing / not a repo) are dropped here (they keep their sidebar group). Sorted: most recently used first, then name. Never throws; runs git off the main thread.
    public func repoChoices(known: [Repo]) async -> [RepoChoice]
}
// GitWorktree protocol additions (+ FakeGitWorktree + ProcessGitWorktree):
//   RepoInfo gains `public var worktreeCount: Int = 1` and `public var requestedPath: String?` (the path asked for; differs from `path` when it was a linked worktree).
```
Update `FakeGitWorktree` so tests can model linked worktrees. Existing contract tests must keep passing (additions are defaulted); add tests where cheap.

## SessionManager (A2)
- `close(sessionId:)`: if the session `isEmptySession` → `store.deleteSession` (no end row); else as today.
- `public func remove(sessionId:)`: kill the terminal if running, `deleteSession`, drop from `sessions`/`bypass`/`hooksMissing`.
- Rename fix per Decisions (`refreshTitles` re-reads rows first; log line).

## ShellModel API (B1/B2 own, coded against the above)
```swift
// B2
public func archiveProject(id: String)                    // any live project (not only the shown one); confirmation via existing ArchiveConfirm when sessions are open
public func removeSession(_ id: String)                  // after UI confirmation; refreshes overview/tabs
public func clearEmptySessions()                         // shown project only; returns via refresh; confirmation first in UI
public var archiveViewOpen: Bool                         // main area shows ArchiveView instead of project/session tabs
public func openArchiveView(); public func closeArchiveView()
public func setTodoProject(_ todoID: String, projectID: String?)
// B1
public var newProjectSheet: NewProjectModel?             // existing; gains `prefill: NewProjectPrefill?`
public struct NewProjectPrefill: Equatable { public var name: String; public var repoPath: String?; public var todoID: String?; public var firstPrompt: String? }
public func startTodoAsProject(_ todoID: String)         // opens the sheet prefilled
// NewProjectModel: steps .repo → .name → .worktree; `repoChoices: [RepoChoice]` (from ProjectService.repoChoices), `repoQuery`, `filteredChoices`, `highlighted`, `moveHighlight(±1)`, `chooseHighlighted()`; optional `startSession: (agent: AgentID, mode: LaunchMode)?` + `firstPrompt`.
// After create with a firstPrompt: start the session (picker agent/mode) and write the prompt as the agent's first input ONLY if the agent supports it: Claude Code accepts the prompt as a trailing argv (`claude "<prompt>"`); for other agents just start the session and show the prompt in the project's todo (do not type into terminals). Add `LaunchSpec`/adapter support: `AgentAdapter.launchCommand(... mode:, prompt: String?)` default ignoring the prompt (Claude overrides: argv + [prompt]).
```

## Ownership (disjoint)
- **A2** (WheelhouseCore + sessions): `Packages/WheelhouseCore/Sources/**`, `Packages/WheelhouseShell/Sources/WheelhouseShell/SessionManager.swift`, `Packages/WheelhouseAgents/Sources/**` (prompt argv). No tests (test-engineer), no UI.
- **B1** (new-project flow, start-as-project): `NewProjectModel*.swift`, `NewProjectSheet*.swift`, new `ShellModel+StartTodo.swift`, new-project parts of `ShellModel+Projects.swift`, `ShellModel+NewProject*.swift`, repo-card row view (new file `RepoCardRow.swift`), `Apps/Wheelhouse/OpenPanelFolderPicker.swift` if needed.
- **B2** (todos UI, archive, session removal, picker hint, header): `Packages/WheelhouseUI/Sources/WheelhouseUI/SidebarRows.swift`, `TodoEntry.swift`, `SidebarView.swift`, `ArchivePopover.swift` (→ `ArchiveView.swift`), `ProjectTimeline.swift`, `ProjectHeader.swift`, `ProjectView*.swift`, `AgentPickerSheet.swift`, `ShellCommands.swift`, `RootShell.swift`, `CenterView.swift`, `TodoListActions.swift`, new `ShellModel+Archive.swift`.
- Shared files (`ShellModel.swift`, `PaneView.swift` CenterActions, `ProjectActions.swift`): small additive edits only, in your own `// MARK:` block, re-read before editing (another agent may have changed it).
- Lead only: Package.swift, project.yml, Makefile, CLAUDE.md, PROGRESS.md. Nobody runs git (subagents never commit).

## Round 3 decisions (user)
- **No "parallel" clustering** in the project timeline: `TimelineDay.sessions` is a flat list per local day, most recent start first (ties: id desc); the view shows one card per row. Supersedes the clustering rules in m4.md §3.5 / overview tests.
- **First prompt for Codex and Pi**: both open interactively with the prompt as a trailing argv (`codex [PROMPT]`, `pi [--] [messages…]`); `--` guard for a leading dash; Pi gets a leading space for a leading "@" (else read as a file). Bypass flag, when chosen, comes before the prompt.
