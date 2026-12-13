# Progress

## M-S Setup — done
- Repo layout, project.yml (XcodeGen), 5 empty packages, Makefile, CLAUDE.md, 5 subagents (.claude/agents), fake-agent stub, design/ frames 1–8.
- `make bootstrap build test` passes; app launches a blank window.
- Design frames split from the PDF (design/*.png, 110 dpi); PDF page order = plan numbering.

## M1 Spike — done, awaiting go/no-go (🛑 gate)
See docs/spike-report.md. Recommendation: proceed. Needs a human visual pass on the terminal (colors, scrollback, mouse, resize, paste) and a decision on the open items there.

## M2 Foundation — done (review blockers fixed)
- WheelhouseCore: models, GRDB store, schema v1 (approved SQL), sidebar snapshot. WheelhouseUI: tokens (muted nudged for 4.5:1), components, snapshot helper. WheelhouseShell: title bar, 3 panes, rail, status bar, persisted layout, shortcuts as menu key equivalents. Debug-only "Load sample data" (uses wheelhouse-debug.sqlite).
- `make test` green (WheelhouseCore 27, IPC 16, WheelhouseUI 7, WheelhouseShell 9, …); Debug + Release build; `make snapshots` → artifacts/snapshots, compared to frames 1 and 7 (docs/decisions/m2-polish.md).
- Not verified by hand: window drag/traffic-light inset, clicking through Debug menu and shortcuts in the running app.

## M3 Live sessions — done (user-verified by hand over several rounds)
- Sessions: ⌘T/`+` start Claude (or fake-agent) in the project cwd; tabs, ⌘\ split, ⌘J dock with shell tabs, Resume (`claude --resume`, fresh start when no transcript), Not-running placeholders after relaunch, ✕ on every tab.
- Live state: bundled `wheelhoused` (supervised, orphan-safe) + `wheelhouse-hook` → SQLite → sidebar/strip/status bar. `idle_prompt` no longer counts as "waiting". Titles follow the agent's own name (/rename) via a cached, off-main transcript poll.
- Shortcuts follow focus (first responder): dock focused → ⌘T new shell, ⌘1–9 shell n, ⌘W close shell, ⇧⌘T reopen shell; agent focused → agent equivalents. ⌘J moves focus into/out of the dock; ⌘` toggles agent/dock. Shift+Return = newline. All app shortcuts are menu key equivalents, so they beat a focused terminal.
- Real-Claude acceptance (haiku, `-p`): 3 parallel sessions idle→working→done/waiting; non-allowlisted command never offers approve; allowlisted → approve → Claude runs it; timeout → native prompt (fail open).
- Reviewed (reviewer pass) and fixed: main-thread transcript scan, hard-coded terminal colours (now from tokens, re-themed on appearance change), daemon never auto-approves unknown sessions, env strip by prefix, wheelhoused quit deadline, a11y labels. Polish vs frame 2: docs/decisions/m3-polish.md.
- Beacon logo (Codex) installed as the app icon + in the hooks sheet. Out-of-scope-for-M3 but shipped.
- Decisions: docs/decisions/m3-exit-codes.md, m3-helper-signing.md (ad-hoc re-sign of embedded helpers; NOT release signing — needs user OK).
- Known gaps: no exit codes from Ghostty on macOS, no IME, status bar has no model/tokens/cost, dock tabs are shared across projects (fix in M4), no AppKit-level test of `performKeyEquivalent` with a real terminal (needs an XCUITest target, M5), light-mode terminal untested by eye.
- Hooks: users install globally (~/.claude/settings.json) via the sheet; Wheelhouse never writes ~/.claude. Dev runs use WHEELHOUSE_CLAUDE_EXTRA_ARGS="--settings <file>".

## M4 Projects & git — accepted by user (2026-11-22)
- WheelhouseCore: `GitWorktree` (ProcessGitWorktree via /usr/bin/git, arg arrays, no --force, paths absolute + `--`), `ProjectService`, doc-link detection, optional `gh` PRs, store CRUD for projects/todos, snapshot changes (archived-only repos grouped, open todo counts). Schema unchanged.
- UI: project view (live/archived/health banners), new-project sheet (⌘N), archive/resume, Todos tab CRUD, per-project dock tabs, beacon in empty states.
- New-session picker (⌘T / `+` / project header): detects installed agents (Claude Code, Codex, Pi); ⌥↩ or the red button starts in bypass-permissions mode (Claude `--dangerously-skip-permissions`, Codex `--dangerously-bypass-approvals-and-sandbox`; Pi has none). Never default, never remembered; tab shows a shield. Codex/Pi are launch-only (no hooks → state stays idle).
- Tests: WheelhouseCore 172, WheelhouseShell 119 (contract tests by test-engineer, temp repos only), snapshots project-live/archived/banner/todos/new-project-sheet. Reviewer pass fixed (worktree path injection, bypass marker lifecycle, archive ordering, stale async guards). Polish: docs/decisions/m4-polish.md.
- Defaults taken for the contract's open questions (user not asked yet): worktree = sibling folder of the repo; archive keeps the worktree; delete-worktree only as a confirmed archived-only action; archive with running sessions asks first; PR list scoped to the project's head branch; summaries not generated.
- Not verified by eye: sheets/popovers/hover/focus; `gh` stderr→reason mapping is a guess; real-repo create/archive/resume needs the manual checklist in docs/milestones/M4.md.

## Open questions
- None (§13 defaults confirmed by user: "do everything yourself").

## M4b — review round (user decisions 2026-11-22) — built, awaiting review
- Spec: docs/contracts/m4b.md. New-project flow is Repo → Name → Worktree with searchable, keyboard-navigable card rows; linked worktrees fold into their main repo (the old bug: picking one resolved to a different path so no row looked selected). Start-as-project from a todo (hover ▶ / right-click / ⌘↩), optional first-prompt session (off by default, bypass never preselected).
- Sessions: remove with confirmation; empty sessions (hooks proven by a `sessionStarted` event, exact default title, no `working` event) auto-discard on close — check+delete is one transaction; "Clear empty sessions…" never touches tabs shown this run. Reviewer-found data-loss risks fixed.
- Todos: full text wraps, project chip (default selected project, changeable), "→ project". Archive: header button, sidebar right-click, ⌃⌘A, any live project; ArchiveView overlay (search, ↑↓/↩, resume). Picker: ⌘↩ = bypass. "Resume last" hidden when nothing to resume. Rename poll re-reads rows each tick.
- App icon fixed (earlier set was blank: the padded wrapper used an external image ref); beacon shows in the Dock.
- Tests: WheelhouseCore 193, WheelhouseShell 165, WheelhouseAgents 31, WheelhouseIPC 43, WheelhouseUI 7.

## M4c — review round 2 (2026-11-22) — built, awaiting review
- Destructive confirmations are token-styled ConfirmSheets (no more red-on-red system alerts; ↩ never confirms a destructive action). Debug ▸ Remove sample data (DEBUG only, sample ids only). Archive list lazy with per-repo cap.
- Two-level (repo → project) searchable picker for todo project chips + "New project…". Todo ▶ / "Run todo" / ⌘↩: linked → agent picker for that project with the todo text as first prompt (prompt bound to that project); unlinked → "Run in which project?"; archived → Resume. New-project sheet skips the repo step when a repo is known ("Repository: X · Change").
- Known gaps: ConfirmSheet ↩/⌘↩/esc defaults untested (harness cannot deliver key equivalents); confirmation state for remove/clear/delete lives in view @State; archive expansion is view-local.

## M5 Command bar & approvals — started 2026-11-22 (user: "Start with M5. I am good on M4 for now.")
- Backlog noted by user (not in plan): onboarding flow (memory: onboarding-flow.md).
- M5 built (2026-11-23): ⌘K command bar (fuzzy, Needs-you/Actions/Recent/Jump, todo mode, 0.35 s arming on ⌘↩ actions), approvals backend (rules in `approval_rules`, byte-exact Bash-only match, wheelhoused reads rules per request, fail-open, revoked re-check, one decision per request, 0600 log with hashes, 30-day prune), inline approval bar (⌥⌘↩, top overlay, full command, review mode + "Always allow this exact command"), rules sheet, single `AppShortcut` registry (disabled menu items swallow their key, so shortcuts never leak to a focused terminal — verified with a standalone AppKit check).
- Review round fixed: ⌘K→⌘↩ approving unseen, ⌥⌘↩ with the bar hidden, arming clock thread/re-arm on pane change, revoke race, same-connection approve, hookGone on failed send, hidden/Zs/default-ignorable chars, hook strict reply parsing, log perms/hashing.
- Real Claude (haiku, -p) check: (a) allowlisted+approve → ran, (b) no answer → timeout fall-through, not run, (c) other command → no approval offered, (d) wheelhoused down → not run. 
- Tests: WheelhouseCore 235, WheelhouseIPC 99, WheelhouseShell 410, WheelhouseAgents 32, WheelhouseUI 20. `make test` now has a 10-minute per-package timeout (a hung run once blocked for hours).
- NOT verified: XCUITest suite compiles but could not run (needs Accessibility approval for the runner in a GUI session); command-bar open <50 ms never measured in the live app; panel/NSPanel appearance, held-key repeat and beeps by eye.

## Backlog (user requests, not in WHEELHOUSE_PLAN.md; see memory notes)
- Onboarding flow: suggest repos from Claude/Codex/Pi history; detect agents; install Claude hooks itself with consent (merge, backup, no copy/paste).
- Import existing sessions (Claude ~987 transcripts, Codex ~35, Pi ~4 on this machine) as closed, resumable Wheelhouse sessions, with a preview.
- Project view: show other worktrees of the repo; PR list should follow the worktree's current branch and show "+N more"; fetch before creating a worktree and base on origin/<default>; "N behind origin/main" + "Update from main".
- DONE 2026-12-01: product renamed Helm → Wheelhouse (done early on request; published at github.com/sanchitkalra/wheelhouse-app). Live install still on old Helm paths; see docs/development.md "Migrating an old Helm install".
- Throwaway sessions: quick sessions not under any project (recommended: a reserved non-git "Scratch" project, no schema change; promote to a real project later).
- DONE 2026-11-23: drag and drop files/images/text onto terminal panes (shell-escaped paths pasted at the prompt, never a newline; images via temp PNG). Not yet: drop highlight, dropping a folder on the sidebar to start a project.

- Diff reviewer with comments (user 2026-11-23): GitHub-style diff review of the PR(s) a session generated; inline comments go straight back to the agent as input to that session. Builds on the M6 reader's diff view. Open: post comments to GitHub too, or agent-only? how are they delivered (paste into the pane vs. queued)?
- M6 decisions (user 2026-11-23): ⌘-click on a terminal path/URL opens it in the reader (Ghostty OPEN_URL; resolve relative to session cwd; `:line:col` scrolls); the reader auto-opens ONLY files the user opens, NOT agent edits (overrides WHEELHOUSE_PLAN auto-open; FSEvents still live-reloads open tabs and marks "editing"); images render inline.
- Diff reviewer decisions (user 2026-11-23): comments go to the agent ONLY (nothing posted to GitHub); queued and submitted as one batch on "Submit review".
- Reader full mode (user 2026-11-23): reader can expand to a full-window tab (beyond the ~50% focus mode) for reading/reviewing; state (tabs, scroll, unsent comments) preserved across side/focus/full; ⇧⌘↩ cycles (key to confirm); diff reviewer defaults to full.
- Extension system (user 2026-11-24, not in plan, after M6/M7): extensions third parties can build. First two: Postgres DB viewer (FK-jump navigation, ⌘[ ⌘], config-defined links) and an AWS extension (DynamoDB); the viewer emits typed external links the AWS extension resolves, brokered by the host. See memory db-viewer-extension.
- M6 path detection (user 2026-11-24): rely on Ghostty's built-in detection first; roll our own (rejoin hard-wrapped paths) only if it falls short on real output.
- M6 UI (user 2026-11-24): expand/collapse icon (diagonal double arrow) in reader header toggles full-window reading; label + tooltip with shortcut; glyph test.
- Order change (user 2026-11-24): build throwaway sessions (M-T) BEFORE M6. M6 contract written, awaiting the user's answers to 10 open questions.
- M6 started 2026-11-26 (user: "build M6 first"; throwaway sessions M-T moved after M6, contract mt.md ready). Open questions answered with the architect's recommended defaults (contract m6.md "Answers").
- Codex (user 2026-11-25): Codex 0.171+ has its own in-terminal reader ("tui_workspace", on by default); plan: launch Wheelhouse-run Codex with `--disable tui_workspace` (verified flag exists; effect on the viewer untested; also removes side chats/sidebar) - awaiting user OK. Codex has hooks (hooks.json, PermissionRequest, trust via /hooks) for a later milestone.
- M6 usable build (2026-11-26, committed 7f1e146, all packages green, Debug build OK). NOT done, deferred until usage allows (user: "usable version now, fixes later"):
  1. Reviewer pass over the M6 diff (agent was stopped; blockers/should-fix unknown). Contract R1-R11, no-network layers, GitDiffProvider safety, key leakage, focus in full mode, a11y labels, vendor.lock check, `make lint`.
  2. `make snapshots` + ui-polisher comparison to design/1-main.png and 6-focus.png.
  3. Missing tests: live Ghostty detection test, git 5 s timeout, web-level live-reload latency, outline keyboard, `make test-ui`.
  4. Perf numbers (500-line markdown <100 ms, edit-to-screen <300 ms) not measured live.
  5. Ghostty detection on REAL Claude/Codex output (hard-wrapped paths and bare names like PLAN.md are NOT detected in synthetic tests); rejoin fallback (contract 2.4.2) unbuilt, needs user approval.
  6. Codex `--disable tui_workspace` launch flag: awaiting user OK.
  7. Prod install (/Applications) not done; the Debug app is at .build/xcode/Build/Products/Debug/Wheelhouse.app.
  8. Docs: HANDOFF.md not yet updated for M6. Throwaway sessions (M-T) is next after M6 (contract mt.md, 9 open questions).
- M6 bugs from the user's first live test (2026-11-26, installed Release build): (1+2) expand/full mode must be a proper TAB in the centre tab strip next to Project/session tabs (sidebar and session tabs stay), not an overlay taking over the screen (changes contract R6-R9; the overlay/focus/approve-inert machinery may go); (3) Source -> Preview loses the 600 px measure (reader.js `show` overwrote --measure with 'none' when the message had no measure; edit drafted, untested); (4) closing the last reader tab must hide the pane (ReaderModel.onEmpty + ShellModel hook drafted, untested). (5) Claude Code captures the mouse, so cmd-click on a path works in the dock shell but not in the Claude pane: needs a bypass (try Shift+cmd) or another approach.
- Follow-up in progress: added regression tests for bugs 3 and 4 and fixed the draft on-empty test compilation. The shell regression passes; the WebKit regression could not exercise WebKit in the restricted environment. The centre-tab change remains unimplemented. Full verification is blocked by sandbox restrictions affecting WebKit, file events, loopback networking and Xcode caches.
- Mouse capture finding (2026-11-26, MouseCaptureLinkTests, real Ghostty surface): with mouse reporting ON (DECSET 1000/1002/1003 + 1006, what Claude Code enables) plain cmd-hover/click finds NO link; cmd+SHIFT hover and click DO (hover=true open=true in every mode); shift alone, ctrl, alt do not. Without reporting plain cmd works. Candidate fix (not built): when cmd is held, also pass the shift bit to ghostty_surface_mouse_pos/button in TerminalSurfaceView.mods, so plain cmd-click works inside mouse-capturing apps.

## Decision 2026-12-10: reader full mode as a centre tab is DEFERRED (user: "right now let it be, don't change this")
- Keep the M6 contract as built (R6–R9: full mode is an overlay). The user's request (M6 bugs 1+2: full mode becomes a tab in the centre strip next to Project/session tabs, sidebar and session tabs stay; overlay/focus/approve-inert machinery may go) is recorded but NOT to be implemented until the user says so. Do not change reader full mode as part of other work.
- Throwaway sessions (M-T) started 2026-12-10 on the user's go-ahead; its 9 open questions take the architect's recommended defaults (contracts/mt.md "Answers").

## M-T Throwaway sessions — built 2026-12-10, awaiting user review
- Redesigned the same day (user): a throwaway is a special project per repo running in the repo's MAIN worktree (no scratch folders, no repo-less sessions; old design in docs/decisions/mt-*superseded.md). Schema v1 unchanged: ordinary `projects` row, id `throwaway:<repoID>`, `branch` NULL, created when an agent is picked (cancel writes nothing). Contract: docs/contracts/mt.md.
- Safety: the main worktree can never be archived/removed/renamed/replaced (refused in ProjectService, the store and the git layer). Non-blocking chip for branch + dirty tree. ⇧⌘N, repo/project context menus, ⌘K typed action. "Move to project…" re-parents a session (same repo, cwd kept). Todos never link to a throwaway.
- Reviewer pass: no blockers. Fixed: stale store snapshot could reset a just-selected throwaway (ShellModel.apply), Move list matched repos by name, silent start failure. Open nits: case-insensitive main-path compare (git still refuses), `createProject` at the main path reuses the `reserved` copy, loadThrowawayCheckout task not cancelled.
- Tests: WheelhouseCore 327+, WheelhouseShell 574, WheelhouseUI 23, all green. NOT done: XCUITests never run (need a GUI session, and UITestSeed must `git init` the seeded repo); `make snapshots` comparison to design/; Claude folder-trust behaviour untested; prod /Applications build not updated.
- M-T close-out (2026-12-13): `make snapshots` run and compared with the design tokens (throwaway view, sidebar row, agent picker: fine). Nits fixed: main-path compare is case-insensitive (ProjectService.createProject), `loadThrowawayCheckout` cancels its previous task. UITestSeed now `git init`s the seeded repo; UI tests no longer assert the app pid. Core 327 / Shell 575 green; prod /Applications build updated 2026-12-13 (includes the absolute-agent-path launch fix 24df97d).
- NOT verified: XCUITests. `make test-ui` was run: the harness could not create /private/tmp dirs (moved socketDir to NSTemporaryDirectory), then even the pre-existing tests (`testCommandBarOpens...`, `testApproveAllowlistedFromPaneBar`) fail ("a row for the project" missing) in this session, so the three throwaway UI tests (picker via ⇧⌘N, cwd = repo path, no Archive) are unproven. Needs a run from the user's own GUI session; Claude folder-trust behaviour is also still untested.

## M-R Releases + updates (started 2026-12-13, owner go-ahead; contract docs/contracts/release.md)
- Step 1 done: MARKETING_VERSION 0.1.0, `make release` (Tools/release.sh, draft GH release, no tag/push), docs/release.md. The script itself has NOT been run (it would create a draft on GitHub).
- Steps 2-4 done (2026-12-13): Sparkle 2.10.1 (app target only; shell sees `UpdateChecking`), App-menu items, title-bar "Update available" badge, warn-with-override alert (Later default), `make release` now deep-signs, signs the appcast and attaches it. EdDSA key generated in the owner's login keychain (public key in project.yml): owner must back it up (docs/release.md). Real upgrade 0.1.0 -> 0.1.1 verified with a local feed (download, EdDSA check, install, relaunch, daemon from new bundle, strict signature OK).
- NOT verified: the warn alert with real running agents; `make release` end to end (it creates a draft on GitHub); the first real release `v0.1.0`; /Applications is still the pre-updater build (install the new one by hand once). The "Check for Updates…" item does not grey out while Sparkle is mid-session (clicking again is harmless).

