# M-T Throwaway sessions (redesigned 2026-12-10)

Goal: a quick agent session in a repo's **main worktree**, as a special project that belongs to that repo (user request 2026-11-23; redesign decided 2026-12-10, see `docs/decisions/mt-redesign.md`). Not in WHEELHOUSE_PLAN.md; its sections 3.3, 3.5, 3.7, 6.3 and 11 still apply. Contract: `docs/contracts/mt.md`. **Schema unchanged**: a throwaway is an ordinary `projects` row with `worktree_path` = repo path, `branch` NULL and id `throwaway:<repoID>`, created on demand, at most one per repo, shown first under its repo.

Scope: `New Throwaway Session` from `⇧⌘N`, the File menu, repo and project-row context menus, and a typed `⌘K` action (normal agent picker; bypass by the existing rules, never default); a non-blocking chip for branch and dirty main checkout; a throwaway project view (no archive, no worktree or PR features, no todos); `Move to project…` on a throwaway session card (re-parent only, same repo, cwd kept); empty-session auto-discard, hooks, approvals, Needs-you and relaunch work as for any session. Not in scope: new worktrees or branches, scratch folders, repo-less sessions, Clear scratch, any file deletion, a "New project…" row in Move, background age-out.
Dependencies: none new. No `Package.swift`, `project.yml`, `Makefile` or `WheelhouseApp.swift` change expected.

## Phases
1. **Architect**: `docs/contracts/mt.md` (done); defaults are listed at its end, no open questions.
2. **Seam commit** (lead): public stubs listed in contract section 10, `ShellModel` stored properties, default-selection helper.
3. **Parallel**: **A** core | **B** model and keys | **C** UI | **D** command bar | **test-engineer** from the contract only.
4. **Integrate** (lead): merge A, B, D, C; `make build test`; `make test-ui` on a GUI session.
5. **Review** (`reviewer`): T1-T11; every path to a worktree removal, archive, branch delete or `git worktree` mutation (service, store, git layer, ShellModel); read-only git for throwaways; cwd = `repos.path`; bypass never default; counts, default selection and repo order ignore throwaways; store coerces todo links; files under ~300 lines; no hard-coded colours or fonts; no new dependency.
6. **Polish**: `make snapshots`; `ui-polisher` checks the throwaway snapshots (contract section 8) against tokens and frames 1 and 8; deviations go in `docs/decisions/`.
7. **Close**: acceptance below, update `PROGRESS.md`, report.

Task order: seam commit; A (`Throwaway` ids, `ensureThrowaway`, safety guards and their tests first, snapshot changes, todo coercion, `moveSession`); B (cwd rule, picker target, selection fixes, shortcut, move); C (row, header, chip, picker note, move sheet, glyphs; can start against stubs); D (typed action); integrate; review; polish.

## Ownership (exact lists in contract section 10; no file edited by two agents)
- A: `WheelhouseCore/Projects/{Throwaway,ProjectService}.swift`, `WheelhouseStore+{Throwaway,Projects,Snapshot,Todos,M4b}.swift`, `WheelhouseStore.swift` (one guard), `Snapshot.swift`, `Git/{GitWorktreeError,ProcessGitWorktree,FakeGitWorktree}.swift`.
- B: `WheelhouseShell/ShellModel+{Throwaway,AgentPicker,Sessions,Projects,Archive,RunTodo,Approvals}.swift`, `SessionManager.swift`, `KeyRouting.swift`, `ShellCommands.swift`.
- C: `WheelhouseShell/Throwaway/*`, `SidebarView`, `Project{Header,View,SideColumn,Timeline,OverflowMenu}`, `TitleBarView`, `TodoListView`, `AgentPickerSheet`, `RootShell`; `WheelhouseUI/{ThrowawayGlyph,SidebarRows}.swift`.
- D: `WheelhouseShell/CommandBar/*`, `ShellModel+CommandBar.swift`.
- test-engineer: `Tests/` dirs, `Tools/fake-agent/*`, snapshot baselines.
- Lead-only: `Package.swift`, `project.yml`, `Makefile`, `CLAUDE.md`, `WHEELHOUSE_PLAN.md`, `PROGRESS.md`, `ShellModel.swift` (stored properties, default selection).

## Acceptance
- [ ] Automated: `make build test` green; every test named in contract section 8 exists and passes; `make test-ui` green (3 new tests) on a GUI session.
- [ ] Schema untouched: `existingV1DatabaseOnlyGainsOneProjectsRow`; a fresh store, sample data and snapshots contain no throwaway.
- [ ] Main worktree safe: `everyRemovalEntryPointRefusesThrowaway` and its siblings pass; a real temp repo's folder, `.git` and branch survive every refused call; no archive route works for a throwaway.
- [ ] Read-only git: `throwawayFlowCallsOnlyStatusAndInspect`; no PR, docs or `git worktree` call for a throwaway.
- [ ] `⇧⌘N` works with a terminal and with a dock shell focused, is disabled under sheets and the bar, nothing leaks into the terminal; `⌘N` still opens New project.
- [ ] Throwaway sessions behave as any other for Needs-you, approve, hooks, `⌘U`, bar jump, open-in-split, relaunch and empty-session discard (the project row stays).
- [ ] Bypass is never default and never remembered.
- [ ] Guardrails: nothing written to `~/.claude`, no new dependency, no schema change, no signing or push.
- [ ] `PROGRESS.md` updated.

## Manual review checklist (user, in the running Debug app against a throwaway repo, then prod)
1. Right-click a repo header and a project row: `New Throwaway Session`; also `⇧⌘N` from a focused agent terminal and from a focused dock shell, and typing `throwaway` in `⌘K`. The picker shows `Runs in your main checkout: <path>` and the branch; esc leaves no new row in the sidebar.
2. Make the checkout dirty: the picker and the throwaway view show the `Uncommitted changes` chip (glyph plus text); Start still works.
3. Choose an agent: a `Throwaway` row (bolt glyph) appears first under the repo, the session runs with `pwd` = the repo path, and the Projects count does not change. The repo order does not change.
4. Throwaway view: no Archive anywhere (button, overflow, right-click, `⌃⌘A`, `⌘K`), no rename, no worktree or PR section, no Todos column; title/status bar show the repo, `Throwaway` and the current branch.
5. Close an untouched session (hooks working): the tab and row vanish, the `Throwaway` project stays. Quit and relaunch with a throwaway tab open: it returns as `Not running`; Resume works.
6. Needs-you: the strip reads `Throwaway · <repo>`; `⌘U`, approve and review work as for any session.
7. `Move to project…` on a throwaway card: lists only live projects of the same repo; the tab moves and keeps running; the card in the target keeps its cwd (the main checkout); a real project's cards have no Move item.
8. Todos: no way to link a todo to a throwaway (todo picker, `⌘K` todo mode, run-in-project).
9. New project: typing the repo's own path as the worktree folder shows `<path> is the repository's main checkout…` and Create stays disabled.
10. VoiceOver: row (`Throwaway, <state>`), warning chip (spoken warning), Move sheet list.
