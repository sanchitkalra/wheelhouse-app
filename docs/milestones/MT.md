# M-T Throwaway sessions (Scratch)

Goal: quick agent sessions that belong to no project (user request 2026-11-23; order change 2026-11-24: build before M6). Not in WHEELHOUSE_PLAN.md; WHEELHOUSE_PLAN.md sections 3.3, 3.5, 3.7, 6.3, 11 still apply. Contracts: `docs/contracts/mt.md`. **Schema unchanged** (schema v1 is user-approved): Scratch is a reserved `repos` row + `projects` row (ids `wheelhouse.scratch.repo` / `wheelhouse.scratch.project`), non-git, with one temp folder per session under `<db dir>/<db stem>-scratch/`.
Scope: pinned Scratch group above the repos (and rail badge), `New throwaway session` from ⇧⌘N, a sidebar `+`/footer row and the command bar (agent picker, normal or bypass by the existing rules), a project view that tolerates a non-git project, empty scratch sessions auto-discarded (folder too), `Clear scratch…` (ConfirmSheet, user-triggered `Older than 7 days` scope, folders with files only with an explicit toggle), `Move to project…` from a scratch session card (re-parent only). Needs-you, approvals, hooks and the command bar treat scratch sessions like any other. Not in scope: background age-out, moving files or cwd, imported sessions landing in Scratch (named seam only: contract decision 12), todos linked to Scratch, command-bar or tab-menu Move, any git feature for Scratch.
Dependencies: none new. No `Package.swift`, `project.yml` or `Makefile` change expected (a new test file list is picked up by the existing targets).

Phases
1. **Architect**: `docs/contracts/mt.md` (done). Lead skims and answers or defaults the open questions (end of the contract).
2. **Seam commit** (lead + A, first hour): public types as compiling stubs (contract section 11), lead adds the `ShellModel` stored properties, `selectedProject` resolving `snapshot.scratch`, `modalOpen`, and `AppShortcut.newScratchSession` registry entry.
3. **Parallel**: **A** core | **B** model and keys | **C** UI | **D** command bar | **test-engineer** tests from the contract only (no implementation reading), fake-agent `pwd` script, snapshot baselines.
4. **Integrate** (lead): merge A, B, D, C in that order; wire `Apps/Wheelhouse/WheelhouseApp.swift` (root from `dbPath()`, `ensureScratch`, `ScratchFolders`, `ScratchTools`, `SessionManager.scratch`; every failure non-fatal); `make build test`; `make test-ui` on a GUI session.
5. **Review** (`reviewer`): S1-S10, deletion paths (every call of `removeIfEmpty`/`removeRecursively` and who can reach them), symlink and `..` handling, TOCTOU window, no git spawned for Scratch, nothing touches `~/.claude`, bypass never default, hidden-not-disabled availability, selection bounce, relaunch loads scratch tabs, files under ~300 lines, no hard-coded colours or fonts, no new dependency.
6. **Polish**: `make snapshots`; `ui-polisher` checks `sidebar-scratch-*`, `rail-scratch-*`, `scratch-view-*`, `clear-scratch-sheet-*`, `agent-picker-scratch-dark` against the tokens and frames 1 and 8 (no dedicated frame); record deviations in `docs/decisions/`.
7. **Close**: acceptance below, update `PROGRESS.md`, report.

Task order inside the milestone
1. Seam commit. 2. A: `Scratch` ids, `ScratchFolders` + confinement tests first, then `ensureScratch`, snapshot field, store guards, `ScratchService`. 3. B: session folder + cleanup, picker target, selection/relaunch fixes, shortcut, move. 4. C: group/rail, header and view tolerance, Clear sheet, Move sheet, glyphs (can start against stubs). 5. D: actions and context tolerance. 6. Integration wiring. 7. Review, polish.

Ownership (exact file lists in contract section 11; no file edited by two agents)
- A: `WheelhouseCore/Scratch/*`, `WheelhouseStore+Scratch.swift`, `Snapshot.swift`, `WheelhouseStore+Snapshot.swift`, `WheelhouseStore+Projects.swift`, `Projects/ProjectService.swift`.
- B: `ShellModel+Scratch.swift`, `SessionManager.swift`, `ShellModel+{AgentPicker,Sessions,Projects,Archive,RunTodo}.swift`, `TodoListActions.swift`, `KeyRouting.swift`, `ShellCommands.swift`.
- C: `WheelhouseShell/Scratch/*`, `SidebarView.swift`, `Project{Header,View,SideColumn,Timeline,OverflowMenu}.swift`, `TitleBarView.swift`, `TodoListView.swift`, `AgentPickerSheet.swift`, `RootShell.swift`, `WheelhouseUI/ScratchGlyph.swift`.
- D: `WheelhouseShell/CommandBar/*`, `ShellModel+CommandBar.swift`, `ShellModel+CommandBarActions.swift`.
- test-engineer: `Tests/` dirs, `Tools/fake-agent/*`, snapshot baselines.
- Lead-only: `Package.swift`, `project.yml`, `Makefile`, `CLAUDE.md`, `WHEELHOUSE_PLAN.md`, `PROGRESS.md`, `Apps/Wheelhouse/WheelhouseApp.swift`, `ShellModel.swift` (stored properties, `selectedProject`, `modalOpen`).

Acceptance
- [ ] Automated: `make build test` green; every test in contract section 9 exists and passes; `make test-ui` green (3 new tests) on a GUI session.
- [ ] Schema untouched: `existingV1DatabaseOnlyGainsTwoRows` passes; a store created without `ensureScratch` has no Scratch rows.
- [ ] Deletion safety: S4/S5/S6/S8/S10 tests green (symlink, `..`, sibling-prefix, foreign entries, content, moved session, foreign cwd, `~/.claude` untouched).
- [ ] No git for Scratch: `scratchSpawnsNoGit`, `projectServiceRefusesScratch`; New project never offers Scratch; archive impossible by every route.
- [ ] ⇧⌘N works with a terminal focused and a dock shell focused, is disabled under sheets and the bar, and nothing leaks into the terminal; ⌘N still opens New project.
- [ ] Scratch sessions behave as any other for Needs-you, approve, hooks, ⌘U, command bar jump and open-in-split.
- [ ] Bypass is never default and never remembered for Scratch.
- [ ] Guardrails: nothing written to `~/.claude`, no new dependency, no schema change, no signing or push.
- [ ] Open questions answered or recorded; `PROGRESS.md` updated.

Manual review checklist (user, in the running Debug app, then prod)
1. Sidebar: a `Scratch` row sits above the repos (also with zero sessions), separated by a hairline; the Projects count does not include it; the rail shows it first with `scr`. Selecting it never changes row height. No chevron, no Archive row, no right-click Archive.
2. ⇧⌘N from a focused agent terminal and from a focused dock shell: the picker opens titled `New throwaway session`; esc leaves your project selected; choosing an agent selects Scratch and starts it. ⌘N still opens New project. The sidebar `+`, the footer row and `⌘K` -> `New throwaway session` (and typing `codex`) do the same. ⌘↩ in the picker/bar starts bypass only for agents that have it; nothing is pre-selected as bypass.
3. In the session: `pwd` is `…/Wheelhouse/wheelhouse-scratch/2026-…-xxxxxxxx` (Debug: `wheelhouse-debug-scratch`). Check whether Claude shows its folder-trust prompt for each new folder (open question 2) and tell me.
4. Close an untouched scratch session (hooks working): the tab, row and folder disappear. Close one where you typed a prompt: it stays in the Scratch view as a closed session. Create a file in a scratch folder and close it: row stays, folder stays.
5. Scratch view: header says `Scratch`, `Throwaway sessions · not a git repo`, no branch/worktree/PR/Todos column, no Archive, no rename; `New session ⌘T` starts another scratch session; empty state copy when there are none; title and status bars read `Scratch` without a branch.
6. Needs-you: make a scratch session ask for permission; the strip shows `Scratch`, ⌘U jumps there, an allowlisted command shows the approval bar, the command bar row approves with ⌘↩.
7. Quit and relaunch with scratch tabs open: they return as `Not running`; Resume works; delete one folder in Finder first, then Resume: an empty folder is recreated and the agent starts.
8. `Clear scratch…` (header button, and ⌘K typed): with closed sessions only the count and `Delete N sessions` show; ↩ cancels (it never confirms); ⌘↩ or a click confirms; a running tab survives. With a folder containing files: the toggle is off by default, the sheet says `K sessions with files stay`; confirm leaves them; turn the toggle on and confirm: only then do they go, and `~/.claude` transcripts are untouched. Switch the scope to `Older than 7 days` and watch the counts change.
9. Put your own folder and a file in the scratch root (Finder), run Clear scratch: they are never touched. Make a symlink named like a scratch folder pointing at a real folder elsewhere: it and its target survive.
10. `Move to project…` on a scratch session card: pick a live project; the tab moves, the session keeps running; Clear scratch no longer lists its folder. `New project…` in the picker opens the sheet prefilled and moves the session after creation. A real project's cards have no Move item.
11. Delete the two rows by hand (or rename the project in the DB): relaunch recreates/repairs them; a user project literally named `Scratch` stays an ordinary project.
12. VoiceOver: Scratch row (`Scratch, <state>`), `+` button, Clear sheet toggle with size, Move picker.
