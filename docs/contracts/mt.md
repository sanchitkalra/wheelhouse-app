# M-T contracts: Throwaway sessions (Scratch)

Schema is unchanged (schema-v1.sql, user-approved; no migration, no new column, no new table). Scratch is **two ordinary rows** (one `repos`, one `projects`) with reserved ids, plus a folder tree on disk. Timestamps are unix seconds UTC. No new package, no new dependency. Decisions are inline (section 10), no separate ADR files (M4/M5 precedent). Extends `m3.md`/`m4*.md`/`m5.md`. "A", "B", "C", "D" are the four implementers of section 11. Built before M6; M6's registry additions merge after this one.

## 0. Invariants (each has a named test in section 9)
- **S1** Scratch is identified **only** by the reserved ids `Scratch.repoID` / `Scratch.projectID`. Name, path, position and status never decide.
- **S2** `ensureScratch` is idempotent, writes only those two rows, and never deletes anything. `WheelhouseStore.init` never calls it (in-memory stores, sample data and snapshots stay scratch-free).
- **S3** No git process is ever spawned with the scratch repo, root or a scratch folder as its subject. Every `ProjectService` entry point refuses scratch with `ProjectError.reserved`.
- **S4** Deletion is confined: only a **direct child directory of the canonical root, whose name matches the pattern Wheelhouse generates (2), that is not a symlink**, can ever be removed. Never the root, never a path with `..`, never a symlink target, never anything else the user put in the root.
- **S5** A folder with content is never deleted without the explicit "also delete folders with files" choice, and without it the session row stays with it (a folder is never separated from its session by Clear scratch).
- **S6** Clear scratch deletes only sessions that are in the Scratch project, closed (not a tab the manager tracks), top-level, and whose `cwd` is a Wheelhouse-made scratch folder. A session with any other `cwd` (future imports) is never deleted by it.
- **S7** Bypass-permissions is never the default and never persisted for scratch (same `chooseAgent`/picker path as every project).
- **S8** Nothing under `~/.claude` (or any agent config) is read, written or deleted by this feature; the sheet says transcripts are not removed.
- **S9** Scratch never appears in: repo groups, archive flows, rename, worktree/branch/PR UI, todo linking, New-project repo choices, `Recent`, the `N live` counts.
- **S10** A session moved out of Scratch protects its folder: a folder is an **orphan** only when no `sessions.cwd` in any project equals it.

## 1. Identity and persistence (WheelhouseCore, A)

### 1.1 Reserved values
```swift
public enum Scratch {
    public static let repoID = "wheelhouse.scratch.repo", projectID = "wheelhouse.scratch.project"   // fixed strings; every other id is a UUID
    public static let name = "Scratch"                                                   // the only display name; the stored name is never shown
    public static func isScratch(repoID: String) -> Bool
    public static func isScratch(projectID: String) -> Bool
}
public struct ScratchRef: Equatable, Sendable { public var repo: Repo, project: Project }
public enum ScratchError: Error, Equatable, Sendable { case pathTaken(String), rootUnusable(String), folderUnsafe(String) }
```
Both are `id TEXT PRIMARY KEY`, so a duplicate **cannot** exist. A user repo/project called "Scratch" is an ordinary row (S1).

### 1.2 `ensureScratch` (one write transaction, run by `WheelhouseApp` right after `WheelhouseStore(path:)`, before `attach`)
```swift
extension WheelhouseStore {
    /// rootPath = canonical scratch root (1.3). On error the app runs with Scratch unavailable (section 5).
    @discardableResult public func ensureScratch(rootPath: String, now: Int) throws -> ScratchRef
}
```
| Found | Action |
|---|---|
| no repo row | insert `(id, "Scratch", rootPath, now)`; if **another** repo already has `path == rootPath` throw `pathTaken` (never steal or edit it) |
| repo row, `path != rootPath` | update path (same conflict check). Existing sessions keep their stored `cwd`; folders under an old root are outside S4 and are never deleted |
| repo row, `name != "Scratch"` | rewrite the name |
| no project row | insert `(id, repo = scratch, "Scratch", branch nil, worktree nil, 'live', plan nil, now, now)` |
| project row archived / wrong `repo_id` / other name | set live / fix repo / fix name. Sessions are not touched (unlike `archiveProject`) |
| both correct | no write |

Deleted rows (manual DB edit) are recreated. Existing DBs: the only change is these two rows (no DDL, forward-only migrator untouched). A failure of `ensureScratch` is logged and **non-fatal**.

### 1.3 Root location
`ScratchFolders.root(besideDatabase: path) -> URL?` = `<dir of the DB>/<db file stem>-scratch`, e.g. `.../Wheelhouse/wheelhouse-scratch` (release) and `.../Wheelhouse/wheelhouse-debug-scratch` (Debug), so a Debug run can never clear prod folders. `nil` for a memory store (Scratch unavailable). `WHEELHOUSE_DB` overrides therefore move the root with the DB (UI tests use a temp dir).

## 2. Folders and confinement (`ScratchFolders`, WheelhouseCore, A)
```swift
public enum FolderState: Equatable, Sendable { case missing, empty, hasContent(items: Int, bytes: Int64, truncated: Bool) }
public struct ScratchFolders: Sendable {
    public let root: URL                                  // canonical (realpath), a real directory, mode 0700
    public init(root: URL) throws                         // creates it 0700; rejects a symlink or non-directory (rootUnusable)
    public static func root(besideDatabase path: String) -> URL?
    public func makeFolder(sessionID: String, at: Int) throws -> String          // creates root/<name>, returns its path
    public func ensureFolder(at path: String) throws                              // resume: recreates a MISSING confined folder (empty)
    public func contains(_ path: String) -> Bool                                  // S4 test, pure + lstat
    public func inspect(_ path: String) -> FolderState                            // bounded: stops at 10_000 entries or 2 s -> truncated
    public func removeIfEmpty(_ path: String) -> Bool                             // drops .DS_Store then rmdir (never recursive); false if unconfined or has content
    public func removeRecursively(_ path: String) throws                          // only after the caller's explicit consent; re-checks contains()
    public func folders() -> [String]                                             // direct children that pass contains()
}
```
- **Name** `yyyy-MM-dd-HHmm-<first 8 hex of the session id, lowercase>` (local time, `en_US_POSIX`), e.g. `2026-11-24-1432-ab12cd34`; pattern `^\d{4}-\d{2}-\d{2}-\d{4}-[0-9a-f]{8}(-\d+)?$`. Sortable, readable in the terminal prompt, collision-free (the id suffix); on an existing name append `-2`, `-3`...
- **`contains(p)`**: `p` standardised (no `..`, no trailing slash); `dirname(p)` realpath-equals `root`; `lastPathComponent` matches the pattern; `lstat(p)` says directory and **not** symlink. (`ensureFolder` checks the would-be name and parent only, since the folder is missing.) Checked again immediately before every removal.
- **Content** = any entry other than `.DS_Store`, including nested directories and symlinks (symlinks are counted, never followed). `bytes` sums regular files only.
- Foreign entries in the root (a file the user dropped, a folder with another name) are invisible to every operation (S4).
- Folders are mode 0700. Everything uses `FileManager`/POSIX on explicit paths, never a shell and never `rm`.

## 3. Clear scratch (`ScratchService`, WheelhouseCore, A)
```swift
public struct ScratchItem: Equatable, Sendable, Identifiable {
    public var id: String                 // session id, or the folder path for an orphan
    public var title: String?             // nil for an orphan folder
    public var folder: String
    public var state: FolderState
    public var lastActivity: Int          // endedAt ?? lastEventAt ?? startedAt; folder mtime for an orphan
}
public struct ScratchPlan: Equatable, Sendable {
    public var removable: [ScratchItem]       // closed session whose folder is missing/empty (row + empty folder go)
    public var withContent: [ScratchItem]     // closed session whose folder has content: only with includeContent
    public var orphansEmpty: [String]         // folders no session references (S10), empty: rmdir
    public var orphansWithContent: [ScratchItem]
    public var skippedRunning: Int            // scratch sessions the manager tracks (tabs): never touched
    public var contentBytes: Int64, contentItems: Int, truncated: Bool
    public var deletableCount: Int { get }    // removable + orphansEmpty (what the default confirm deletes)
}
public struct ScratchResult: Equatable, Sendable { public var sessionsDeleted: Int, foldersDeleted: Int, kept: Int, failures: [String] }
public final class ScratchService: Sendable {
    public init(store: WheelhouseStore, folders: ScratchFolders, now: @escaping @Sendable () -> Int = { Int(Date().timeIntervalSince1970) })
    /// Does file I/O: call off the main actor. olderThanDays nil = everything closed. Never mutates.
    public func plan(excluding tracked: Set<String>, olderThanDays: Int?) throws -> ScratchPlan
    /// Re-validates every item right before touching it (state may have changed since the plan).
    public func clear(_ plan: ScratchPlan, includeContent: Bool, excluding tracked: Set<String>) throws -> ScratchResult
}
```
Rules: candidates are top-level (`parent_session_id IS NULL`) scratch sessions with `ended_at IS NOT NULL`, not in `tracked`, whose `cwd` passes `folders.contains` (S6). Age filter: `lastActivity < now - days*86400`. At `clear`, per item: re-read the row (still in Scratch, still closed, still not tracked) and re-`inspect` the folder; a folder that gained content since the plan, without `includeContent`, is **kept** and counted in `kept`. Order: delete the row tree (`deleteSession`, one transaction, existing) **then** the folder (`removeIfEmpty`; `removeRecursively` only with `includeContent` and for `withContent`); a folder failure goes to `failures` and the folder becomes an orphan listed next time. Orphans with content are deleted only with `includeContent`. Orphan = a `folders()` entry not in `store.sessionCwds()` (a plain `SELECT DISTINCT cwd FROM sessions`, compared in Swift, no `LIKE`).

## 4. Store additions (A, `WheelhouseStore+Scratch.swift`, existing tables only)
```swift
extension WheelhouseStore {
    public func sessionCwds() throws -> Set<String>                                        // S10
    public func scratchSessions() throws -> [Session]                                      // project_id == Scratch.projectID, top-level
    /// "Move to project": session + all descendants get project_id = target (must be live and not Scratch, else StoreError.notFound / ProjectError.reserved);
    /// target last_active_at = now. cwd untouched. Only sessions currently in Scratch can be moved.
    public func moveSession(id: String, toProject: String, now: Int) throws
    public func repos() throws -> [Repo]                                                   // CHANGED: excludes the reserved repo (S9); `repo(id:)` still returns it
    public func createProject(...)                                                         // CHANGED: throws ProjectError.reserved for Scratch.repoID
}
```
`SidebarSnapshot` gains `public var scratch: RepoGroup?` (default nil, additive init parameter): the reserved repo with its single live project row (`archivedCount` 0). `groups` **excludes** the reserved repo, `liveCount` excludes it, `needsYou` includes scratch sessions (they come from open sessions of live projects, as today). `ProjectService.{archive, resume, inspect, recreateWorktree, relocateRepo, removeWorktree}` and `createProject` throw `ProjectError.reserved` for scratch (S3); `ProjectError` gains `reserved`.

## 5. Availability (what the user sees when Scratch cannot exist)
| Condition | `scratchAvailable` | UI |
|---|---|---|
| in-memory store, snapshots, previews | false | nothing (no group, no button, no action); ⇧⌘N disabled |
| `ensureScratch` threw (`pathTaken`, DB error), or `ScratchFolders.init` threw | false | same, logged once; the rest of the app is unaffected |
| root present, `snapshot.scratch != nil`, `manager != nil` | true | everything below |

Hidden, not disabled (no dead controls). Scratch is **always shown** when available, even with no sessions (discoverability).

## 6. Sessions in Scratch (WheelhouseShell, B)

### 6.1 Folder per session
`SessionManager` gains `@ObservationIgnored var scratch: ScratchFolders?` (set by `ShellModel`). In `newSession(projectId:...)`: for `Scratch.projectID` the cwd is `try scratch.makeFolder(sessionID: id, at: now())` instead of `worktreePath ?? repo.path`; order = folder, then row insert (on insert failure `removeIfEmpty`), then launch. A folder failure returns nil and sets `ShellModel.projectError = "Couldn't create a scratch folder: <reason>"` (shown in the project view banner). Titles, `WHEELHOUSE_SESSION_ID`, hooks, approvals and the empty-session rule are the generic ones.
- **Auto-discard**: after `deleteSessionIfEmpty(id) == true` for a scratch session, `scratch.removeIfEmpty(cwd)`. A folder that still has content stays (orphan, offered later). Sessions the rule cannot prove empty (Codex/Pi, hooks not installed) are not discarded; Clear scratch handles them.
- **Resume** of a scratch session whose folder vanished: `ensureFolder(at: cwd)` first (empty folder, same path, so the agent's own cwd-keyed history still resolves), then the normal resume. A `cwd` that fails `contains` is launched as stored (never recreated).
- **Remove session** (hard delete, M4b) leaves the folder; it becomes an orphan.
- **Relaunch**: `attach(manager:)` loads open sessions for `snapshot.groups` **and** `snapshot.scratch` (else scratch tabs would silently disappear after a restart).

### 6.2 ShellModel API (`ShellModel+Scratch.swift`; stored properties added by the lead in the seam commit)
```swift
// stored (lead): scratchTools: ScratchTools?  (folders + ScratchService)   clearScratch: ClearScratchModel?
//                movePicker: MoveSessionRequest?   agentPickerScratch: Bool (reset to false when agentPickerOpen becomes false)
public struct MoveSessionRequest: Equatable, Sendable { public var sessionID: String, title: String }
extension ShellModel {
    public var scratchAvailable: Bool { get }
    public var scratchSelected: Bool { get }                       // selectedProjectID == Scratch.projectID
    public var shownRealProject: (repo: Repo, project: Project)? { get }   // shownProject, nil when it is Scratch (todos, run-todo, new-project context use this)
    public func selectScratch()                                    // select(projectID:) + select(tab: .project)
    public func openScratchPicker()                                // ⇧⌘N, sidebar +, bar: agentPickerScratch = true; same sheet and guards as openAgentPicker, but works while an archived project is viewed
    public func startScratchSession(agent: AgentID, mode: LaunchMode)   // selectScratch() then startSession; bypass only where supported (as chooseAgent)
    public func requestClearScratch()                              // builds ClearScratchModel, plan off the main actor
    public func requestMove(sessionID: String)                     // sets movePicker (scratch sessions only)
    public func move(sessionID: String, toProject: String)         // store.moveSession, manager re-parent, syncTabs, refresh
}
```
`chooseAgent` routes to `startScratchSession` when `agentPickerScratch`; the picker header reads `New throwaway session` with the muted line `Runs in a fresh temporary folder. Not a git repo.`; the first-prompt binding is unused. `selectedProject` (ShellModel.swift, lead) resolves `snapshot.scratch` too, **otherwise `apply(_:)` would bounce the selection off Scratch on every refresh**. `modalOpen` gains `clearScratch != nil || movePicker != nil`.

### 6.3 Promote = "Move to project…" (the minimum viable behaviour)
One operation, one entry point: a **scratch session card** (Scratch project view) has a context-menu item and hover button `Move to project…`. It opens the same two-level, searchable repo -> project list the todo chip uses (it reads `snapshot.groups`, so Scratch is absent) with a last row `New project…`, which opens the New project sheet with `NewProjectPrefill(name: <session title unless it is a default title>, moveSessionID:)`; on `finishNewProject` the session is moved into the new project.
- **Does**: re-parents the session row (and its descendants) to the chosen live project. The running terminal keeps running; the tab leaves Scratch and appears in the target project (terminals are keyed by session id). History, approvals, events travel with the row.
- **Does not**: copy or move files, restart the agent, change `cwd`, or touch git. The session keeps working in its scratch folder; the user asks the agent to move files if wanted. The folder is protected from Clear scratch by S10.
- Archived targets are not offered. Not offered for a session of a real project. No command-bar or tab-menu entry in v1 (open question 3).

## 7. UI (WheelhouseShell views, C; no business logic in views)

### 7.1 Sidebar and rail
- **Scratch group**: pinned **above** all repo groups in the Projects segment (hidden in Todos/Watchers): one row built from the shared row parts (`StateGlyph` of the highest-priority state, name `Scratch`, a count only if 2+ sessions need you, relative time) with the `ScratchGlyph.group` icon, no chevron, no archive row, no context menu, plus a trailing `+` (`ScratchGlyph.add`, tooltip `New throwaway session  ⇧⌘N`). Selecting the row opens the Scratch project view; selection never changes its height (26 px). A hairline separates it from the repos.
- **Footer**: under `New project  ⌘N` a second `ActionRow("New throwaway session", hint: "⇧⌘N")`. The Projects segment count excludes Scratch.
- **Rail**: first badge, tiny label `scr`, glyph overlay as every badge; VoiceOver `Scratch, <state text>`.
- Needs-you strip/rail badge/⌘U: unchanged; rows read `Scratch` as the project name.

### 7.2 Scratch project view (tolerating a non-git project)
| Surface | Behaviour for Scratch | Test |
|---|---|---|
| `loadInspection` | no git, no `gh`: `inspection = ProjectInspection(status: WorktreeStatus(health: .ok), docs: [])`, `pullRequests = .list([])` | `scratchSpawnsNoGit` (fake git call count 0) |
| `unsafeToStartSessions` | false | `scratchNeverUnsafe` |
| Header | repo line `Scratch` + muted `Throwaway sessions · not a git repo` instead of the Live badge; title `Scratch`, not renamable (no overflow menu); meta = created date and session count only (no branch, worktree, docs); buttons: `New session ⌘T`, `Resume last ↩` when applicable, `Clear scratch…` (`ScratchGlyph.clear`); **no Archive** | `scratchHeaderModel` |
| Side column (Todos, PRs) | omitted | `scratchHasNoSideColumn` |
| Timeline | flat, as today; cards get `Move to project…` | `scratchCardHasMove`, `realProjectCardHasNoMove` |
| Empty | `EmptyState(title: "No throwaway sessions", message: "Start one with New throwaway session ⇧⌘N. Each gets its own temporary folder.")` | `scratchEmptyState` |
| ⌘T | normal: picker for the selected project (= Scratch) | `cmdTInScratchStartsScratchSession` |
| Title bar / status bar | `Scratch` only (not `Scratch / Scratch`), no branch or ahead count | `scratchTitleAndStatus` |
| Archive (⌃⌘A, bar, menu, context menu) | disabled / hidden / no-op; `ProjectService.archive` throws `reserved` | `scratchCannotBeArchived` |
| New project | repo list and preselected repo never include Scratch; opened from Scratch it starts at the repo step | `newProjectNeverOffersScratch` |
| Todos | never linked to Scratch (`shownRealProject`); the todo chip lists and bar todo-mode cycling exclude it | `todosNeverLinkToScratch` |
| Dock shell | cwd = scratch root | `dockCwdIsRoot` |

### 7.3 Clear scratch sheet (`ClearScratchSheet` + `ClearScratchModel`, `ConfirmSheet`, destructive style: **Cancel is the ↩ default; confirm needs a click or ⌘↩**)
Opened from the header button and the bar action `Clear scratch…`, never from a shortcut. The plan runs off the main actor (sheet shows `Looking…`); `tracked = manager.sessions.keys`.
- Title `Clear scratch?`. Body `Deletes N closed throwaway sessions and their empty folders. Running sessions are not touched. Transcripts the agent keeps itself (for example under ~/.claude) are not removed.`
- Scope: segmented `All closed` / `Older than 7 days` (the optional age-out; **user-triggered only**, no background deletion). Counts update from one plan per scope.
- When `withContent + orphansWithContent` is non-empty: an **off-by-default** toggle `Also delete K folders that contain files (12 MB)` with up to 5 folder names (`10,000+ items` when truncated). Without it the body adds `K sessions with files stay.`
- Confirm button `Delete N sessions` (`Delete N sessions and K folders` with the toggle on); disabled at 0 (body then `Nothing to clear.` and only `Done`). A result line afterwards when `kept` or `failures` are non-zero.
- a11y: sheet labelled `Clear scratch`; the toggle's value is spoken with the size.

### 7.4 Glyphs (`WheelhouseUI/ScratchGlyph.swift`, like `ReaderGlyph`)
`group = "square.dashed"`, `add = "plus"`, `clear = "trash"`, `move = "arrow.right.square"`; each has `label` and `help` strings (`Scratch`, `New throwaway session  ⇧⌘N`, `Clear scratch…`, `Move to project…`). Always rendered through `ShellIconButton`/`Fonts.icon`. Session states reuse `StateGlyph`; no new state glyph.

## 8. Entry points, command bar, shortcut (B, D)

### 8.1 Shortcut (one registry, `KeyRouting.swift`)
Chord check against the registry and M6. Taken: `⌘K ⌘B ⌥⌘B ⇧⌘↩ ⌘J ⌘W ⇧⌘T ⌘N ⌘T ⌃⌘A ⌘U ⌘<backtick> ⌘<backslash> ⌥⌘↩ ⌘1-9`, and M6's `⇧⌘O ⇧⌘[ ⇧⌘] ⇧⌘D`. **`⇧⌘N` is free**: `AppShortcut.newScratchSession`, title `New Throwaway Session`, chord `("n", [.command, .shift])`, File menu under `New Session`.

| Shortcut | Menu item | terminal focused | dock shell focused | sheet open | command bar open |
|---|---|---|---|---|---|
| ⇧⌘N | New Throwaway Session | scratch agent picker | scratch agent picker (never a dock shell) | ignored | ignored |

Disabled when `!scratchAvailable`. `⌘N` is still New Project; neither chord reaches the terminal (disabled menu items swallow their key, m5.md 4.1).

### 8.2 Command bar (D; extends m5.md 2.3, 2.5, 6)
`CommandBarActionID` gains `newScratchSession`, `clearScratch`. `IndexedProject` gains `isScratch: Bool` (default false); Scratch is in `live` (so it is jumpable and `selected` works) with `repoName "Scratch"`.

| Action | Visible | Enabled when | Empty-query list |
|---|---|---|---|
| newScratchSession | `scratchAvailable` | `manager != nil`, agents detected and non-empty (it does not depend on the selected project, so no `sessionBlock`) | yes (a fifth everyday action, after `newSession`) |
| clearScratch | typed only, and Scratch has any closed session | always | no |

Rows: `New throwaway session` with trailing installed agents; typing an agent name replaces it with `New throwaway session · Codex` (reuse `newSessionCands`, parametrised by target, ids `action:newScratchSession[.<agent>]`); `↩` starts the default agent normally, `⌘↩` bypass (inert and hint hidden when unsupported, never a silent downgrade), `⌘\` inert. Keywords `scratch throwaway quick temp scrap`. `clearScratch` `↩` opens the sheet. Other rows tolerate Scratch: `newSession` reads `New session in Scratch`, `newProject` has no `in <repo>` subtitle and preselects nothing when Scratch is selected, `archiveProject` hidden, `Recent` excludes Scratch, `N live` counts exclude Scratch, todo-mode chip cycling excludes it, the cache key includes the Scratch project id. Needs-you rows, approve, review and `⌘\` open-in-split behave as for any project.

## 9. Tests (every state, shortcut and glyph)
**WheelhouseCore** (temp dirs and temp DBs only, no git):
- `ScratchStoreTests`: `ensureCreatesBothRowsOnce`, `ensureIsIdempotentAndWritesNothingTwice`, `ensureRecreatesDeletedRows`, `ensureRepairsNameStatusRepoId`, `ensureDoesNotTouchSessions`, `pathTakenByUserRepoThrowsAndChangesNothing`, `ensureFollowsMovedRoot`, `storeInitDoesNotCreateScratch` (S2), `reposExcludesScratch`, `snapshotGroupsExcludeScratchAndExposeIt`, `liveCountExcludesScratch`, `needsYouIncludesScratchSessions`, `sampleSnapshotEqualityUnchanged`, `moveSessionMovesTreeAndBumpsTarget`, `moveRejectsArchivedAndScratchTargets`, `sessionCwdsReturnsAllProjects`, `existingV1DatabaseOnlyGainsTwoRows` (open a v1 file seeded with data, ensure, diff every table).
- `ScratchFoldersTests` (S4/S5): `makeFolderNameMatchesPattern`, `collisionGetsSuffix`, `rootIs0700`, `symlinkRootRejected`, `containsAcceptsOnlyDirectChildWithPattern`, `rejectsDotDotAndRootAndSiblingPrefix` (`root-evil`), `rejectsSymlinkChildEvenToAnotherScratchFolder`, `rejectsSymlinkedParent`, `foreignEntriesInvisible`, `removeIfEmptyNeverRecursive`, `dsStoreOnlyCountsAsEmpty`, `nestedEmptyDirCountsAsContent`, `symlinkInsideCountsAndIsNotFollowed`, `removeRecursivelyUnlinksSymlinkNotTarget` (target outside root survives), `removeRecursivelyRefusesUnconfined`, `inspectTruncatesAtBound`, `ensureFolderRecreatesMissingOnly`, `ensureFolderRefusesUnconfined`.
- `ScratchServiceTests`: `planBuckets` (empty, missing, content, orphan empty, orphan content, running), `clearNeverTouchesRunningTabs`, `clearKeepsSessionWithContentWithoutConsent` (S5), `clearWithConsentDeletesRowThenFolder`, `folderThatGainedContentSinceThePlanIsKept`, `sessionMovedSinceThePlanIsSkipped`, `movedSessionFolderIsNotAnOrphan` (S10), `clearNeverDeletesSessionWithForeignCwd` (S6, the import seam guard), `clearOnlyTopLevelSessions`, `olderThanFilter`, `orphanContentNeedsConsent`, `folderFailureReportedAndRelisted`, `neverTouchesClaudeDir` (S8: a fake `~/.claude` sibling is byte-equal after plan and clear), `projectServiceRefusesScratch` (every method, S3).

**WheelhouseShell** (fake backend, fake git, temp root):
- `ScratchSessionTests`: `newScratchSessionMakesFolderThenRow`, `cwdIsTheFolderNotTheRoot`, `folderFailureSetsProjectErrorAndNoRow`, `insertFailureRemovesFolder`, `emptyScratchSessionDiscardedOnCloseRemovesFolder`, `discardKeepsFolderWithContent`, `codexSessionNotDiscarded`, `resumeRecreatesMissingFolder`, `resumeLeavesUnconfinedCwdAlone`, `scratchTabsReloadedAfterRelaunch`, `bypassNotDefaultNotPersistedInScratch` (S7), `selectedProjectResolvesScratchAndSurvivesApply`, `scratchSpawnsNoGit`, `scratchNeverUnsafe`, `cmdTInScratchStartsScratchSession`, `removeSessionLeavesFolder`.
- `ScratchModelTests`: `scratchAvailableTable` (section 5, every row), `openScratchPickerFlagsTarget`, `chooseAgentRoutesToScratchAndSelectsIt`, `pickerWorksWhileArchivedViewed`, `cancelledPickerKeepsSelection`, `startScratchSessionBypassOnlyWhereSupported`, `shownRealProjectNilForScratch`, `todosNeverLinkToScratch`, `newProjectNeverOffersScratch`, `scratchCannotBeArchived` (⌃⌘A, bar, context menu), `moveSessionReparentsAndTabMoves`, `moveToNewProjectPrefillThenMoves`, `moveOffersNoArchivedOrScratchTarget`, `moveOnlyForScratchSessions`, `needsYouRowForScratchSessionLikeAnyOther`, `approvalForScratchSessionLikeAnyOther`, `modalOpenCoversClearAndMove`, plus the section 7.2 test names.
- `ClearScratchModelTests`: `defaultIsCancelAndConfirmNeedsClick` (↩ = Cancel), `scopeSwitchRecomputesCounts`, `contentToggleOffByDefault`, `confirmTitleReflectsToggle`, `nothingToClearOnlyDone`, `resultLineOnKeptAndFailures`, `copyMentionsClaudeTranscriptsNotRemoved`.
- `KeyRoutingTests` additions: `newScratchChordIsFreeAndUnique`, `newScratchHasRowInEveryContext`, `newScratchIgnoredInSheetAndBar`, `newScratchOpensScratchPickerFromTerminalAndDock`, `newScratchDisabledWhenUnavailable`, `shellCommandsListNewScratch`, `plainCommandNStillNewProject`.
- Command bar: availability-table rows for the two actions, `newScratchAgentRowReplacement`, `newScratchBypassInertWhenUnsupported`, `newProjectRowHasNoRepoSubtitleInScratch`, `recentAndLiveCountExcludeScratch`, `todoModeChipExcludesScratch`, `archiveHiddenInScratch`, `clearScratchTypedOnly`, `scratchJumpableAndSelectable`, `cacheKeyIncludesScratch`.

**WheelhouseUI**: `ScratchGlyphTests` (four symbols distinct, non-empty `label`/`help`, `help` of `add` contains `⇧⌘N`).

**Snapshots** (dark + light, `png.count > 10_000`): `sidebar-scratch-{dark,light}.png` (group above repos, selected state, needs-you glyph variant), `rail-scratch-dark.png`, `scratch-view-{empty,sessions}-dark.png`, `clear-scratch-sheet-{default,with-files}-dark.png`, `agent-picker-scratch-dark.png`. No design frame exists; judged against the tokens and frames 1 and 8.

**UI tests** (`make test-ui`, GUI session; added to `WheelhouseUITests`): `testNewScratchShortcutOpensPickerFromTerminal` (⇧⌘N -> `agentPicker`, esc; `stdin.log` unchanged), `testScratchSessionRunsInTempFolder` (fake agent prints `pwd`; it matches the pattern under the temp root), `testEmptyScratchDiscardedOnClose` (folder gone, group row remains).

## 10. Decisions
1. **Reserved ids, not names or paths** (S1): ids are primary keys, so duplicates are impossible and renames are harmless; a user project called "Scratch" stays a normal project. The path is `UNIQUE`, so a squatter is detected, not overridden.
2. **Two rows, no schema change**: rejected nullable `project_id` (schema v2). `ensureScratch` is app wiring, not a migration, so DBs created by tests, previews and wheelhoused never get Scratch.
3. **`snapshot.scratch` beside `groups`, not inside it**: every existing consumer of `groups` (archive, neighbors, repo lists, todo pickers, counts) ignores Scratch for free (S9); only the few that must see it (selection, relaunch load, command bar, rail) opt in explicitly.
4. **A folder per session, deleted with its session**: isolation, and the agent's cwd-keyed history keeps resolving on resume. A single shared folder would mix files and make Clear scratch unsafe.
5. **Wheelhouse only ever deletes folders it names** (pattern + direct child + non-symlink): the strongest confinement that needs no bookkeeping table; the root can hold user files safely.
6. **Orphan = unreferenced by any session** (S10): makes Move-to-project safe without a flag column.
7. **No background age-out**: only a user-triggered `Older than 7 days` scope inside the confirmed sheet. Automatic deletion of user files was judged not worth the risk (open question 4).
8. **Promote re-parents only** (6.3): moving the cwd breaks an agent's cwd-keyed resume; copying files is the agent's job. One op covers "move to project" and "make a project from this".
9. **Picker target flag instead of selecting Scratch first**: cancelling the picker leaves the user's project selected; choosing selects Scratch.
10. **⇧⌘N**: pairs with ⌘N (New Project) and is free in the registry and M6.
11. **Scratch root beside the DB** with a stem-derived name: Debug and prod never share folders.
12. **Imports (future seam, not built)**: imported sessions with no matching repo will be inserted with `project_id = Scratch.projectID` and their original `cwd`. S6 already guarantees Clear scratch cannot delete them (their `cwd` is not a Wheelhouse-made folder) and S4 that their folders are never touched. Nothing else is added now.

## 11. Split for parallel implementers (disjoint ownership; files stay under ~300 lines)
Lead-only: `Package.swift` files, `project.yml`, `Makefile`, `CLAUDE.md`, `WHEELHOUSE_PLAN.md`, `PROGRESS.md`, `Apps/Wheelhouse/WheelhouseApp.swift` (compute the root from `dbPath()`, `ScratchFolders(root:)`, `ensureScratch`, build `ScratchTools`, set it on the model and on `SessionManager`; all failures non-fatal, section 5), and in `ShellModel.swift`: the stored properties of 6.2, `selectedProject` resolving `snapshot.scratch`, `modalOpen`. **Seam commit first**: every public type above as a compiling stub (`Scratch`, `ScratchRef`, `ScratchFolders`, `ScratchService`/`ScratchPlan`, `ScratchGlyph`, `AppShortcut.newScratchSession`, `CommandBarActionID` cases, `IndexedProject.isScratch`, `SidebarSnapshot.scratch`, `ClearScratchModel`/`MoveSessionRequest` shells).

- **A: core** owns `WheelhouseCore/Scratch/{Scratch.swift, ScratchFolders.swift, ScratchPlan.swift, ScratchService.swift}`, `WheelhouseStore+Scratch.swift` (new), `Snapshot.swift`, `WheelhouseStore+Snapshot.swift`, `WheelhouseStore+Projects.swift` (`repos()`, `createProject` guard), `Projects/ProjectService.swift` (`reserved`).
- **B: model and keys** owns `WheelhouseShell/ShellModel+Scratch.swift` (new), `SessionManager.swift`, `ShellModel+AgentPicker.swift`, `ShellModel+Sessions.swift`, `ShellModel+Projects.swift` (inspection skip, new-project context, `finishNewProject` move), `ShellModel+Archive.swift` (guards), `ShellModel+RunTodo.swift` (`NewProjectPrefill.moveSessionID`), `TodoListActions.swift` (`shownRealProject`), `KeyRouting.swift`, `ShellCommands.swift`.
- **C: UI** owns `WheelhouseShell/Scratch/*` (new: `ScratchRowView`, `ScratchHeaderParts`, `ClearScratchSheet`, `ClearScratchModel`, `MoveToProjectSheet`), `SidebarView.swift` (group, footer row, rail), `ProjectHeader.swift`, `ProjectView.swift`, `ProjectSideColumn.swift`, `ProjectTimeline.swift` (card menu), `ProjectOverflowMenu.swift`, `TitleBarView.swift`, `TodoListView.swift` (`shownRealProject`), `AgentPickerSheet.swift` (scratch header), `RootShell.swift` (sheets, status bar), `WheelhouseUI/ScratchGlyph.swift`.
- **D: command bar** owns `WheelhouseShell/CommandBar/*` (`CommandBarTypes`, `CommandBarEngine`, `CommandBarEngine+Actions`, `CommandBarModel`), `ShellModel+CommandBar.swift`, `ShellModel+CommandBarActions.swift`.
- **test-engineer** owns `Tests/` dirs, `Tools/fake-agent/*` (a script that prints `pwd`), snapshot baselines; writes from this contract without reading implementations.
- Seams: D calls B's `openScratchPicker`/`startScratchSession`/`requestClearScratch`; C calls B's `requestMove`/`move`/`requestClearScratch`/`openScratchPicker`/`selectScratch` and reads A's snapshot field; B and C use fakes (`FakeGitWorktree`, fake backend, temp-dir `ScratchFolders`) until integration.

## Open questions for the user
1. **Shortcut ⇧⌘N** for `New Throwaway Session`. Recommended: yes.
2. **Claude's folder-trust prompt (verify, cannot be pre-empted)**: each fresh scratch folder may trigger "Do you trust this folder?" because Wheelhouse must not write `~/.claude` (guardrail). If it does on every session, options: accept it, or trust the scratch root yourself once if Claude honours parent-folder trust. Recommended: verify with a real session first, then accept.
3. **Promote entry points**: only the scratch session card (`Move to project…`). Add a tab context-menu item and a command-bar action? Recommended: card only for v1.
4. **Age-out**: v1 has no automatic deletion at all, only the user-triggered `Older than 7 days` scope. Want a launch-time prompt ("12 scratch sessions older than 7 days, clear?") later? Recommended: no, revisit after use.
5. **Hookless agents** (Codex, Pi, or Claude without hooks) can never be proven empty, so they are not auto-discarded and need Clear scratch. Accept? Recommended: yes.
6. **Dock cwd in Scratch** is the scratch root (lists all session folders). Alternative: the selected session's folder. Recommended: root for now.
7. **Remove session** inside Scratch leaves its folder (listed as an orphan in Clear scratch). Alternative: also offer to delete the folder in that confirm. Recommended: leave.
8. **Scratch always visible** in the sidebar, even with no sessions. Recommended: yes.
9. **Todos never link to Scratch** (no project context to run them in). Recommended: yes.


## Answers (2026-12-10, user: "implement throwaway sessions now"; architect defaults taken)
1. ⇧⌘N yes. 2. Verify the trust prompt with a real session after build; accept it. 3. Card only. 4. No age-out. 5. Accepted. 6. Dock cwd = scratch root. 7. Remove leaves the folder. 8. Scratch always visible. 9. Todos never link to Scratch.
