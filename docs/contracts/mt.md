# M-T contracts: Throwaway sessions (redesigned 2026-12-10)

A **Throwaway** is an ordinary `projects` row that belongs to one repo and runs in that repo's **main worktree** (the repo path itself). No new worktree, no branch, no scratch folder, no Scratch repo, no repo-less sessions. **Schema v1 is unchanged** (`projects.worktree_path` and `branch` are nullable, `projects` has no unique path; verified in `schema-v1.sql`). No new package or dependency. Decisions: inline (section 9) plus `docs/decisions/mt-redesign.md` (why the design changed). Extends `m4.md`/`m5.md`; the old design is in `docs/decisions/mt-*-superseded.md` and is not binding.

## 0. Invariants (each has a named test in section 8)
- **T1 Identity.** A throwaway is identified **only** by the reserved id `throwaway:<repoID>`. Name, path, branch, position never decide. A user project named "Throwaway" is an ordinary project.
- **T2 Ensure.** `ensureThrowaway` is idempotent, creates/repairs only that one row, never deletes, and is called on demand (starting a session), never by `WheelhouseStore.init`, snapshots or sample data. At most one per repo (the id is the primary key).
- **T3 Main worktree is never removed.** Every entry point that archives, removes or replaces a worktree, deletes a branch, or runs a mutating `git worktree` command refuses a throwaway or the main checkout path (section 2). Defence in depth: service, store and git layer each refuse.
- **T4 Read-only git.** For a throwaway only `inspectRepo` and `status` run (branch name, dirty flag). No `gh`/PR query, no doc detection, no branch-based feature.
- **T5 cwd.** A throwaway session's `cwd` is the repo's current `repos.path`, never `projects.worktree_path`, never a new folder. Agents start through the normal picker; bypass is never the default and never persisted (same `chooseAgent` path).
- **T6 Warning never blocks.** A dirty main checkout or a non-default branch shows a chip; starting is never prevented by it.
- **T7 Not a normal project.** A throwaway is never archived, renamed, a default selection, a neighbour after archive, a new-project target, or counted in project counts.
- **T8 Todos never link to a throwaway.** Enforced in the store (one choke point): a throwaway id as `project_id` is stored as NULL (repo tag kept).
- **T9 Move is re-parent only.** Same repo, live non-throwaway target, `cwd` untouched, no file or git work.
- **T10 Schema untouched.** An existing v1 DB gains at most one `projects` row per used repo.
- **T11 New project never targets the main worktree** (path equal to the repo path is refused).

## 1. Identity and persistence (WheelhouseCore, A)
```swift
public enum Throwaway {
    public static let idPrefix = "throwaway:", displayName = "Throwaway"     // displayName is cosmetic; stored in projects.name
    public static func projectID(forRepo repoID: String) -> String            // idPrefix + repoID
    public static func isThrowaway(projectID: String) -> Bool                 // hasPrefix(idPrefix); every other id is a UUID (or "p-..." sample ids)
    public static func repoID(ofThrowaway projectID: String) -> String?
}
extension Project { public var isThrowaway: Bool { get } }                    // id-based only

extension WheelhouseStore {
    /// One write transaction. Repo missing -> StoreError.notFound. No change when already correct (no spurious observation tick).
    @discardableResult public func ensureThrowaway(repoId: String, now: Int) throws -> Project
    /// Re-parent: session + descendants (descendantSessionIds) -> project_id = target; target.last_active_at = now. cwd untouched. One transaction, re-validates.
    public func moveSession(id: String, toProject: String, now: Int) throws
}
public enum MoveSessionError: Error, Equatable, Sendable { case notInThrowaway, notTopLevel, wrongRepo, targetNotLive, targetIsThrowaway }
```
| `ensureThrowaway` finds | Action |
|---|---|
| no row | insert `(id, repo, "Throwaway", branch NULL, worktree_path = repo.path, 'live', plan NULL, now, now)` |
| row, wrong `name` / `status` / `worktree_path` / non-NULL `branch` | repair those columns only (set live, path = current `repos.path`, branch NULL). Sessions are not touched |
| row correct | no write |

`worktree_path` is informational (kept equal to `repos.path`, repaired on ensure, e.g. after `relocateRepo`); behaviour always reads `repos.path` (T5).

**Snapshot** (`WheelhouseStore+Snapshot.swift`, `Snapshot.swift`): the throwaway is a normal live row in its repo's `RepoGroup.live` (today ordered `last_active_at desc`, verified), placed **first** (stable partition after that order). Changes:
- `RepoGroup.projectCount` (live rows that are not throwaways); `SidebarSnapshot.liveCount` uses it, and so does the repo header count (`RepoHeaderView(liveCount: g.live.count)` in SidebarView today). The group sort key is its first **non-throwaway** live row (a throwaway never reorders repos).
- `SidebarSnapshot.firstSelectableProjectID: String?` = first live row that is not a throwaway.
- `NeedsYouItem.projectName` for a throwaway is `"Throwaway · <repo name>"` (the strip shows no repo).
- `sample(now:)` and its equality with "Load sample data" are unchanged (no throwaway rows).

## 2. Safety: the refusal table (T3, T4, T11)
`ProjectError` gains `reserved` and `notMainCheckout(path: String)`; `GitWorktreeError` gains `mainWorktree(path: String)`. Copy (single place, `message`): `reserved` = `The main checkout can't be archived, renamed or removed from Wheelhouse.` · `mainWorktree` = `<path> is the repository's main checkout. Wheelhouse never removes or replaces it.` · `notMainCheckout` = `<path> is a linked worktree, not the repository's main checkout.`

| Entry point (verified to exist) | Throwaway / main-path behaviour |
|---|---|
| `ProjectService.archive`, `resume`, `recreateWorktree`, `removeWorktree` (by project id) | throw `ProjectError.reserved` before any store or git call |
| `ProjectService.createProject` | throws `reserved` when the realpath of `worktreePath` equals the realpath of the repo's main root (T11); `NewProjectModel` shows the `mainWorktree` copy via preflight |
| `GitWorktree.preflight` (Process + Fake) | `worktreePath` == main root: returns `.mainWorktree` in place of `.pathExists` (same ordering slot) |
| `GitWorktree.removeWorktree`, `restoreWorktree`, `createWorktree` (Process + Fake) | explicit check, independent of git's own refusal: realpath(`worktreePath`) == `inspectRepo(...).path` -> `.mainWorktree`, before any git mutation |
| `WheelhouseStore.archiveProject`, `renameProject`, `setProjectStatus(_, .archived)` | throw `ProjectError.reserved` for a throwaway id |
| `ShellModel.archive(id:)`, `archiveSelectedProject`, bar `archiveProject`, header/overflow Archive, context-menu Archive | no-op / hidden / disabled (`⌃⌘A` disabled for a selected throwaway) |
| `ProjectService.relocateRepo(repoId:)` | allowed (repo-level, no worktree change); the throwaway row is repaired on the next ensure |

`ProjectService` additions:
```swift
extension ProjectService {
    /// inspectRepo(repo.path) must resolve to the same canonical path, else throws notMainCheckout (a repo row that points into a linked worktree).
    /// Errors from inspectRepo (repoMissing, notAGitRepo) propagate unchanged. Then store.ensureThrowaway. No other git call.
    public func ensureThrowaway(repoId: String) async throws -> Project
    /// git.status(repoPath: repo.path, branch: nil, worktreePath: repo.path); never throws. worktreeMissing/branchMissing are reported as .repoMissing.
    public func mainCheckoutStatus(repoId: String) async -> WorktreeStatus
}
```
`inspect(projectId:)` for a throwaway returns `ProjectInspection(status: mainCheckoutStatus, docs: [])` (T4). Facts used: `ProcessGitWorktree.status` already runs `symbolic-ref`, `status --porcelain` and `rev-list` inside the given path, and every git call sets `GIT_OPTIONAL_LOCKS=0` (m4.md section 1), so inspection takes no index lock. The existing `.repoMissing` banner and `Locate repository…` flow then covers a missing repo; `Recreate worktree` is never offered for a throwaway. `ShellModel.loadInspection` already skips the PR source when `project.branch` is nil (ShellModel+Projects.swift:52), which holds for a throwaway.

## 3. Sessions (WheelhouseShell, B)
- `SessionManager.newSession` (today `cwd: p.worktreePath ?? r.path`, SessionManager.swift:112) uses `r.path` when `p.isThrowaway` (T5). `resume` is unchanged (uses the stored `cwd`).
- Titles, `WHEELHOUSE_SESSION_ID`, hooks, approvals (byte-exact, Bash only), Needs-you, `deleteSessionIfEmpty` on close, relaunch are the generic paths. The throwaway **project row is never deleted** when its last session is discarded. Relaunch: `attach(manager:)` already loads open sessions of every live project in `snapshot.groups` (ShellModel+Sessions.swift:18), which includes throwaways.
- Two sessions may run in the same checkout at once (no lock; default 10).

```swift
// ShellModel+Throwaway.swift (new). Stored by the lead in ShellModel.swift:
//   agentPickerThrowawayRepoID: String? (reset to nil when agentPickerOpen becomes false), movePicker: MoveSessionRequest?,
//   throwawayCheckout: ThrowawayCheckout?
public struct ThrowawayCheckout: Equatable, Sendable { public var repoID: String, path: String, status: WorktreeStatus }
public struct MoveSessionRequest: Identifiable, Equatable, Sendable { public var id: String /* session id */, title: String, repoName: String, repoPath: String }
extension ShellModel {
    public var throwawayContextRepo: Repo? { get }              // shownProject?.repo (also while an archived project is viewed)
    public var pickerThrowawayRepoID: String? { get }           // agentPickerThrowawayRepoID ?? repo of the selected throwaway
    public func openThrowawayPicker(repoID: String? = nil)      // nil = throwawayContextRepo. Same guards as openAgentPicker minus the archived-view guard
    public func startThrowawaySession(repoID: String, agent: AgentID, mode: LaunchMode)   // Task: ensureThrowaway -> select(projectID:) -> startSession(agent:mode:)
    public func loadThrowawayCheckout(repoID: String)           // Task: mainCheckoutStatus -> throwawayCheckout (picker open, throwaway selected, app activation)
    public func requestMove(sessionID: String)                  // only for a session whose project is a throwaway
    public func move(sessionID: String, toProject: String)      // store.moveSession, manager re-parent, syncTabs, refresh; errors -> projectError
}
```
- `openThrowawayPicker`: `agentPickerThrowawayRepoID = repoID`, `agentPickerOpen = true`, `loadThrowawayCheckout`. **Nothing is written until an agent is chosen** (cancel leaves no row).
- `chooseAgent` captures `agentPickerThrowawayRepoID` **before** closing the sheet (closing resets it, ShellModel.swift:86 `didSet`), then routes to `startThrowawaySession` (bypass only where `supportsBypass`, as today). Failure of `ensureThrowaway` sets `projectError = Self.message(error)`: no session, banner shown.
- `ShellModel.message` (ShellModel+Projects.swift:138) maps the three new errors. `ShellModel.init` and `apply(_:)` default selection use `snapshot.firstSelectableProjectID` (today `groups.first?.live.first?.id`, ShellModel.swift:151 and :190, which would otherwise select the throwaway). `neighbor(of:)` (ShellModel+Archive.swift) and `todoPickerGroups` (ShellModel+RunTodo.swift) skip throwaways.
- **Move (T9)**: `moveSession` requires the session to be top-level and in a throwaway, and the target to be live, not a throwaway, and in the **same repo** (`MoveSessionError`). The running terminal keeps running; the tab leaves the throwaway view (terminals are keyed by session id). **Decision: moved sessions keep their `cwd`** (the main checkout). Re-pointing it would break agent resume, which is keyed by cwd. Caveat shown once in the sheet: `Only the session moves. It keeps working in <repo path>; no files are moved.` After the move, a resume starts the agent in the main checkout, not in the target project's worktree.

## 4. Warning (T6)
```swift
public struct ThrowawayNote: Equatable, Sendable {                 // pure, WheelhouseShell/Throwaway/ThrowawayNote.swift
    public var location: String        // "Runs in your main checkout: ~/code/payments-service"
    public var branch: String          // "On main" | "Detached HEAD" | "" when status unknown
    public var dirty: Bool             // status.isDirty (false unless health == .ok)
    public var warningText: String?    // "Uncommitted changes"  (nil when clean)
    public var accessibilityLabel: String   // "Runs in your main checkout ~/code/payments-service. On main. Warning: uncommitted changes. This session will work in it."
    public init(path: String, status: WorktreeStatus?)
}
```
Rendered as a small chip row (glyph `ThrowawayGlyph.warning` + text, so never colour alone; `Fonts.uiSmall`; tokens only) in the throwaway project view and in the agent picker (under the header). `status == nil` (still loading) shows only `location`. It never disables Start and never prompts.

## 5. UI (WheelhouseShell/WheelhouseUI, C; no logic in views)
| Surface | Behaviour for a throwaway | Test |
|---|---|---|
| Sidebar row (`ProjectRowView`, WheelhouseUI) | first under its repo header; label `Throwaway` + `ThrowawayGlyph.row` before it, plus the normal `StateGlyph`; no `onArchive`, no Archive context item; VoiceOver `Throwaway, <state>`; height stays 26 px | `throwawayRowGlyphAndLabel` |
| Repo header count / Projects segment | exclude throwaways (`projectCount`, `liveCount`) | `countsExcludeThrowaway` |
| Rail | badge name `Throwaway · <repo>` (a11y); first in its group | `railBadgeName` |
| Context menus | repo header (new `.contextMenu` in `SidebarView`; none exists today) and every project row of the repo: `New Throwaway Session` | `contextMenuStartsThrowaway` |
| Header | repo line + `StatusBadge("Throwaway")`; title `Throwaway` (no rename; overflow shows only `Clear empty sessions…`); meta: `Main checkout <~path>`, current branch from `inspection.status.branch` (never `project.branch`, which is NULL), `Created`, session count; no docs links; buttons `New session ⌘T`, `Resume last ↩`; **no Archive, no Delete worktree, no PR** | `throwawayHeaderModel` |
| Side column | omitted (no Todos, no PRs) | `throwawayHasNoSideColumn` |
| Note chip row | section 4, below the header meta | `throwawayNoteChipShown` |
| Empty | `EmptyState("No throwaway sessions", "Start one with New Throwaway Session ⇧⌘N. It runs in your main checkout, on its current branch.")` | `throwawayEmptyState` |
| Timeline card | context item + hover button `Move to project…` (`ThrowawayGlyph.move`); real-project cards have none | `throwawayCardHasMove`, `realProjectCardHasNoMove` |
| Move sheet (`MoveSessionSheet` + `MoveSessionModel`) | title `Move session to project`; list of live non-throwaway projects of the same repo (↑↓ ↩ esc); empty: `No other live projects in <repo>. Create one with New project ⌘N.`; caveat line from section 3 | `moveListSameRepoLiveOnly`, `moveEmptyCopy` |
| Title bar / status bar | `<repo> / Throwaway`; branch = current branch from inspection (`RootShell` builds `StatusBarInfo(branch:)` from `project.branch` today, RootShell.swift:99) | `throwawayStatusBarBranch` |
| Banner | repo missing: existing `Repository not found` + `Locate repository…` | `throwawayMissingRepoBanner` |
| Todos UI | link/unlink items hidden when a throwaway is shown; todo picker excludes it | `todosNeverLinkToThrowaway` |

`ThrowawayGlyph` (`WheelhouseUI/ThrowawayGlyph.swift`, like `ReaderGlyph`): `row = "bolt"`, `warning = "exclamationmark.triangle"`, `move = "arrow.right.square"`, each with `label`/`help`; always via `Fonts.icon`/`ShellIconButton`.

## 6. Shortcut and command bar (B, D)
**Registry check** (`AppShortcut` in KeyRouting.swift, verified). Taken chords: ⌘K, ⌘B, ⌥⌘B, ⇧⌘↩, ⌘J, ⌘W, ⇧⌘T, ⌘N, ⌘T, ⌃⌘A, ⌘U, ⌘ backtick, ⌘ backslash, ⌥⌘↩, ⌘1 to ⌘9, and M6's ⇧⌘O, ⇧⌘[, ⇧⌘], ⇧⌘D. **⇧⌘N is free**: `AppShortcut.newThrowaway`, title `New Throwaway Session`, chord `("n", [.command, .shift])`, added to `all`, `chord`, `title`, and to the `.newItem` group in `ShellCommands` after `newSession`. `perform` -> `openThrowawayPicker()`.

| Shortcut | terminal | dock shell | reader | sheet | command bar |
|---|---|---|---|---|---|
| ⇧⌘N | throwaway picker | throwaway picker (never a dock shell, unlike ⌘T) | throwaway picker | ignored | ignored |

`KeyRouting.behaviour` already returns `.ignored` for `.sheet` and for everything but ⌘K/⌘W in `.commandBar`, so no new rule; the disabled item swallows the key. Extra enablement in `ShellCommands.extraEnabled`: `throwawayContextRepo != nil`. `⌘N` stays New Project.

**Command bar (D)**: `CommandBarActionID.newThrowawaySession`; `IndexedProject.isThrowaway` (default false, set from `Throwaway.isThrowaway`); `CommandBarCommand.startThrowaway(agent:bypass:)` runs `startThrowawaySession` for `shownProject.repo` with the same semantics as `chooseAgent` (bypass inert where unsupported, never a silent downgrade).

| Action | Visible | Enabled when | Empty-query list |
|---|---|---|---|
| newThrowawaySession | `selected != nil` (it has a repo) | agents detected and non-empty; not blocked by the selected project's `sessionBlock` (it does not use that project's worktree) | **no, typed only** (keeps the four everyday actions) |

Row `New throwaway session in <repoName>`; typing an agent name yields `... · Codex` (generalise `newSessionCands` with a `throwaway: Bool`; ids `action:newThrowawaySession[.<agent>]`); keywords `throwaway scratch quick temp`. Other rows: `archiveProject` hidden when `selected.isThrowaway`; `Jump to project` `N live` and the todo-mode chip cycle (CommandBarModel.swift:181) exclude throwaways; a throwaway is jumpable and appears in Recent like any project (the subtitle is the repo name); the cache key is unchanged (it is built from `snapshot.groups`).

## 7. Interactions
- **Archive**: never archivable (T7). A repo whose only live project is a throwaway still shows its group (its sessions must stay reachable).
- **New-project flow**: the user picks a repo, not a worktree, so the main worktree is reachable only by typing its path in the worktree field (default is the sibling `<repo>-<slug>`, NewProjectModel.swift:55); `createProject` and preflight refuse it (T11). The repo list is unchanged (a throwaway needs a visible repo).
- **Lists/counts/neighbours/todo pickers**: sections 1 and 3. **Relaunch**: section 3.
- **Archive view and popover**: `archivedProjects(search:)` and `archivedProjects(repoId:)` exclude throwaway ids in SQL (`substr(id,1,10) <> 'throwaway:'`, no `LIKE`).

## 8. Tests (every state, shortcut and glyph; temp dirs/DBs, fakes, no user data)
**WheelhouseCore** (`ThrowawayStoreTests`, `ThrowawaySafetyTests`):
- T1/T2: `idIsDerivedFromRepoOnly`, `userProjectNamedThrowawayIsOrdinary`, `ensureCreatesRowOnce`, `ensureIsIdempotentNoWrite`, `ensureRepairsNameStatusPathBranch`, `ensureLeavesSessionsAlone`, `ensureUnknownRepoThrowsNotFound`, `storeInitAndSampleCreateNoThrowaway`, `onePerRepoTwoReposTwoRows`.
- T10: `existingV1DatabaseOnlyGainsOneProjectsRow` (seeded v1 file, diff every table).
- T3: `everyRemovalEntryPointRefusesThrowaway` (table: service archive/resume/recreate/removeWorktree with both `deleteBranch` values, store archive/rename/setProjectStatus(.archived), git remove/restore/create with the repo path; real temp repo: folder, `.git`, branch intact; `FakeGitWorktree.calls` empty), `removeWorktreeRefusesMainPathEvenWhenGitWould`, `createProjectRefusesMainPathAsWorktree`, `preflightReportsMainWorktreeNotPathExists`, `ensureRefusesLinkedWorktreeRepoRow` (`notMainCheckout`).
- T4: `throwawayFlowCallsOnlyStatusAndInspect` (ensure, inspect, mainCheckoutStatus, start, move: Fake calls empty, no PR source call), `inspectReturnsNoDocs`, `missingCheckoutMapsToRepoMissing`, `statusReportsBranchAndDirtyReadOnly` (real temp repo: porcelain result, `.git/index` mtime unchanged).
- Snapshot: `throwawayRowFirstInGroup`, `groupSortIgnoresThrowaway`, `liveCountAndProjectCountExclude`, `firstSelectableSkipsThrowaway`, `needsYouNameIncludesRepo`, `sampleSnapshotEqualityUnchanged`, `archivedListsExcludeThrowaway`.
- T8: `addTodoCoercesThrowawayLinkToNil`, `updateTodoCoerces`, `setTodoProjectCoercesAndKeepsRepoTag`.
- T9: `moveReparentsTreeAndBumpsTarget`, `moveKeepsCwd`, `moveRejectsOtherRepo`, `moveRejectsArchivedAndThrowawayTargets`, `moveRejectsRealProjectSession`, `moveRejectsChildSession`.

**WheelhouseShell** (`ThrowawaySessionTests`, `ThrowawayModelTests`, `ThrowawayNoteTests`, `ThrowawayUITests`):
- T5: `sessionCwdIsRepoPath`, `cwdFollowsRelocatedRepo`, `bypassNotDefaultNotPersisted`, `bypassOnlyWhereSupported`, `emptyThrowawaySessionDiscardedKeepsProjectRow`, `throwawayTabsReloadedAfterRelaunch`, `needsYouAndApprovalLikeAnySession`.
- Picker/start: `openPickerFlagsRepoAndWritesNothing`, `cancelledPickerLeavesNoRow`, `chooseEnsuresSelectsAndStarts`, `ensureFailureSetsProjectErrorNoSession`, `pickerWorksWhileArchivedViewed`, `commandTInThrowawayStartsThrowawaySession`.
- T7: `defaultSelectionSkipsThrowaway`, `neighborSkipsThrowaway`, `cannotBeArchivedByAnyRoute` (⌃⌘A, bar, context, header), `todoPickerExcludesThrowaway`, `newProjectMainPathShowsMainWorktreeCopy`.
- T6: `noteForCleanDetachedDirtyUnknown`, `noteA11yLabel`, `dirtyNeverBlocksStart`, `checkoutLoadedOnPickerOpenAndSelect`.
- T9: `moveReparentsAndTabLeaves`, `moveOnlyForThrowawaySessions`, `modalOpenCoversMovePicker`.
- Keys (`KeyRoutingTests` additions): `newThrowawayChordIsFreeAndUnique`, `newThrowawayHasRowInEveryContext`, `newThrowawayIgnoredInSheetAndBar`, `newThrowawayOpensPickerFromTerminalAndDock`, `newThrowawayDisabledWithoutRepo`, `shellCommandsListNewThrowaway`, `plainCommandNStillNewProject`.
- Command bar: `newThrowawayTypedOnly`, `newThrowawayAgentRowReplacement`, `newThrowawayBypassInertWhenUnsupported`, `newThrowawayNotBlockedBySessionBlock`, `archiveHiddenForThrowaway`, `liveCountAndTodoChipExcludeThrowaway`, `throwawayJumpable`.
- UI rows: the section 5 test names; `ThrowawayGlyphTests` (three symbols distinct, non-empty `label`/`help`).
- **Snapshots** (dark + light, `png.count > 10_000`): `sidebar-throwaway-{dark,light}.png`, `rail-throwaway-dark.png`, `throwaway-view-{empty,sessions-dirty}-dark.png`, `agent-picker-throwaway-dirty-dark.png`, `move-session-sheet-dark.png`. No design frame; judged against tokens and frames 1 and 8.
- **UI tests** (`make test-ui`): `testNewThrowawayShortcutOpensPickerFromTerminal` (`stdin.log` unchanged), `testThrowawaySessionRunsInRepoPath` (fake agent prints `pwd`, equals the temp repo), `testThrowawayNeverShowsArchive`.

## 9. Decisions
1. **Reserved id `throwaway:<repoID>`, not a flag, name or path.** Primary key gives uniqueness and idempotency for free; `worktree_path` is not unique so it cannot identify; a column would be a schema change.
2. **Ensure on demand, after the user chooses an agent.** Cancelling the picker writes nothing; init and snapshots stay clean.
3. **Behaviour reads `repos.path`; `worktree_path` is a repaired mirror.** `relocateRepo` cannot strand a throwaway.
4. **Three-layer refusal for T3.** One missed UI route cannot remove the main checkout; the git layer does not rely on git's own refusal.
5. **Read-only git only** (`inspectRepo` + `status`); PR and docs features assume a stored branch and are skipped.
6. **Moved sessions keep `cwd`.** Resume is cwd-keyed; re-pointing would orphan history. Cost: a moved session still works in the main checkout (stated in the sheet).
7. **Counts, default selection and repo order ignore throwaways**, so adding one changes nothing a user counts on.
8. **Todo link enforced in the store** (coerce to NULL): the UI has many link routes (`addTodo(linkToShown:)`, `linkTodoToShown`, `setTodoProject`, bar todo mode, `runTodo(_:in:)`).
9. **Typed-only bar action**; discoverability comes from `⇧⌘N`, the File menu and the sidebar context menus.
10. **⇧⌘N** pairs with ⌘N; free in the registry and M6.

## 10. Split for parallel implementers (disjoint files; each stays under ~300 lines)
**Seam commit first** (lead, compiling stubs): `Throwaway` + `Project.isThrowaway`, `ensureThrowaway`/`moveSession`/`MoveSessionError`, `ProjectError.reserved/notMainCheckout`, `GitWorktreeError.mainWorktree` (+ `message`), `ProjectService.ensureThrowaway/mainCheckoutStatus`, `RepoGroup.projectCount`, `SidebarSnapshot.firstSelectableProjectID`, `AppShortcut.newThrowaway` (+ chord/title/`all`), `CommandBarActionID.newThrowawaySession`, `CommandBarCommand.startThrowaway`, `IndexedProject.isThrowaway`, `ThrowawayCheckout`/`MoveSessionRequest`/`ThrowawayNote`/`ThrowawayGlyph` shells, and the `ShellModel` stored properties of section 3 plus the `firstSelectableProjectID` default selection (ShellModel.swift, lead-only).
- **A core**: `Packages/WheelhouseCore/Sources/WheelhouseCore/Projects/Throwaway.swift` (new), `WheelhouseStore+Throwaway.swift` (new), `Projects/ProjectService.swift`, `Git/GitWorktreeError.swift`, `Git/ProcessGitWorktree.swift`, `Git/FakeGitWorktree.swift`, `WheelhouseStore+Projects.swift`, `WheelhouseStore.swift` (`setProjectStatus` guard only), `WheelhouseStore+Snapshot.swift`, `Snapshot.swift`, `WheelhouseStore+Todos.swift`, `WheelhouseStore+M4b.swift` (`setTodoProject`, `archivedProjects(search:)`).
- **B model and keys** (`Packages/WheelhouseShell/Sources/WheelhouseShell/`): `ShellModel+Throwaway.swift` (new), `SessionManager.swift`, `ShellModel+AgentPicker.swift`, `ShellModel+Sessions.swift`, `ShellModel+Projects.swift` (`message`), `ShellModel+Archive.swift`, `ShellModel+RunTodo.swift` (`todoPickerGroups`), `ShellModel+Approvals.swift` (`modalOpen`), `KeyRouting.swift`, `ShellCommands.swift`.
- **C UI**: `Throwaway/*` (new: `ThrowawayNote`, `ThrowawayChipRow`, `MoveSessionModel`, `MoveSessionSheet`), `SidebarView.swift`, `ProjectHeader.swift`, `ProjectView.swift`, `ProjectSideColumn.swift`, `ProjectTimeline.swift`, `ProjectOverflowMenu.swift`, `TitleBarView.swift`, `TodoListView.swift` (hide link items), `AgentPickerSheet.swift`, `RootShell.swift` (picker params, move sheet, status-bar branch); in WheelhouseUI: `ThrowawayGlyph.swift` (new), `SidebarRows.swift` (`ProjectRowView` throwaway style, `RepoHeaderView` menu hook).
- **D command bar**: `CommandBar/CommandBarTypes.swift`, `CommandBar/CommandBarEngine+Actions.swift`, `CommandBar/CommandBarModel.swift`, `CommandBar/ShellModel+CommandBarActions.swift`, `ShellModel+CommandBar.swift` (`isThrowaway`).
- **test-engineer**: `Tests/` dirs, `Tools/fake-agent/*` (only if `pwd` printing is missing), snapshot baselines; writes from this contract without reading implementations.
- Seams: D calls B's `openThrowawayPicker`/`startThrowawaySession`; C calls B's `requestMove`/`move`/`openThrowawayPicker` and reads A's snapshot fields; B and C use `FakeGitWorktree` and an in-memory store until integration. No `WheelhouseApp.swift` wiring is needed (no root path, no new service).

## Open questions for the user
None.

## Answers/defaults taken (change any by saying so)
1. ⇧⌘N for New Throwaway Session. 2. A throwaway never reorders repos and is not counted as a project. 3. The bar action is typed-only. 4. Move targets are existing live projects of the same repo only (no "New project…" row). 5. Moved sessions keep their cwd (the main checkout). 6. A throwaway can never be archived or renamed. 7. Todos never link to it (store coerces). 8. Entry points: ⇧⌘N, File menu, repo and project-row context menus, ⌘K typed; no sidebar footer row. 9. The dirty/branch chip is read when the picker opens, a throwaway is selected, or the app activates; not on every wheelhoused push. 10. Several concurrent throwaway sessions in one checkout are allowed, with no lock. 11. A repo row whose path is not the main checkout cannot host a throwaway (`notMainCheckout`).
