# Wheelhouse — handoff (2026-11-23)

Read this first in a fresh session, then `CLAUDE.md`, `WHEELHOUSE_PLAN.md` (source of truth for behaviour; `design/*.png` wins on visuals) and `PROGRESS.md` (milestone log + backlog). Memory notes live in `~/.claude/projects/-Users-sanchitkalra-work-helm-coder/memory/` (indexed by `MEMORY.md`).

## What Wheelhouse is
Native macOS SwiftUI app that orchestrates many AI coding-agent sessions (Claude Code live; Codex and Pi launch-only). Hierarchy: **Repo → Project → Session**. A project owns one git worktree + branch (sibling folder of the repo). Terminals are embedded Ghostty (GhosttyKit, Zig, Metal). Live state comes from Claude hooks → `wheelhouse-hook` → Unix socket → `wheelhoused` → SQLite → UI.

## Working mode
- I act as the **lead**: plan, delegate to subagents (`.claude/agents/`: architect, implementer, test-engineer, reviewer, ui-polisher), integrate, verify. Subagents never run git; the lead commits (trailer: `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`). Disjoint file ownership per agent; `project.yml`, `Package.swift`, `Makefile`, `CLAUDE.md`, `PROGRESS.md` are lead-only.
- Flow per milestone: architect writes `docs/contracts/mN.md` + `docs/milestones/MN.md` → implementers → test-engineer (from the contract) → reviewer → ui-polisher → fix → user review. The user reviews by hand in the running app and sends screenshots; fix rounds are named M4b, M4c.
- User style: terse, wants real fixes, reports bugs with screenshots. They said "You can do everything yourself". Do not start a new milestone without their go-ahead.

## Status
- M-S setup, M1 spike, M2 foundation, M3 live sessions, M4 projects & git (+ rounds M4b, M4c), **M5 command bar & approvals**: built and committed (40 commits, working tree clean at handoff). M4 accepted by the user. **M5 awaits the user's review.**
- Next per plan: **M6 Reader** (WKWebView markdown/code/diff pane, vendored markdown-it + highlight.js, FSEvents auto-open), then **M7 polish & hardening** (empty/error states, crash recovery, window restoration, About, README, signing documented not executed). The user's backlog items (below) have no milestone slot yet; onboarding + session import + hooks-install should go before M7.
- Tests (last run, all green): WheelhouseCore 235, WheelhouseIPC 99, WheelhouseShell 410, WheelhouseAgents 32, WheelhouseTerminal 10, WheelhouseUI 20. One known issue in WheelhouseIPC (`appWriteInProgressDoesNotBlockRuleRead`, wheelhoused sink writes can wait out a 5 s DB busy timeout; still fails open).
- The XCUITest suite (`Tests/UI`, `make test-ui`) compiles but has **never run**: it needs Accessibility permission for the test runner in a GUI session.

## Build, run, test
- `make build` (XcodeGen + xcodebuild, Debug at `.build/xcode`), `make test` (per-package `swift test`, 10-minute timeout each), `make snapshots`, `make ghosttykit`. Release build: `xcodebuild -project Wheelhouse.xcodeproj -scheme Wheelhouse -destination 'platform=macOS' -configuration Release -derivedDataPath .build/xcode-rel build`.
- **Prod install**: the user runs `/Applications/Wheelhouse.app` (Release, ad-hoc signed, own DB `~/Library/Application Support/Wheelhouse/wheelhouse.sqlite`) all day. Install with `ditto .build/xcode-rel/Build/Products/Release/Wheelhouse.app /Applications/Wheelhouse.app` after quitting it (`osascript -e 'tell application "Wheelhouse" to quit'`). **Quitting closes their running Claude tabs** (they return as "Not running — Resume"), so ask first unless they said to restart.
- Debug runs: `open -n .build/xcode/Build/Products/Debug/Wheelhouse.app --env WHEELHOUSE_CLAUDE_EXTRA_ARGS="--settings /tmp/wheelhouse-e2e/settings.json"` (debug DB `wheelhouse-debug.sqlite`, Debug menu has Load/Remove sample data). Never inject keystrokes into the frontmost app without checking it is the Debug instance.
- Gotchas learned: the embedded helper binaries must be `rm`+re-signed in the build phase (stale signature made wheelhoused die at launch); launching Wheelhouse from inside a Claude session leaks `CLAUDE_*` env (Wheelhouse strips them at startup); `ImageRenderer` cannot draw TextField/ScrollView (views switch to a static layout when `wheelhouseFreezeMotion`); SwiftUI sheets/key equivalents cannot be driven from the test harness; a test run once hung for hours (cause unknown), hence the `make test` timeout.

## Architecture map
- `Packages/WheelhouseCore` (models, GRDB store, schema v1 **user-approved, do not change**, git/worktree service, project service, approvals rules/sanitiser), `WheelhouseIPC` (+`WheelhouseDaemon`: wheelhoused engine), `WheelhouseAgents` (adapters, installed-agent detection, launch modes/prompt argv), `WheelhouseTerminal` (only module importing GhosttyKit), `WheelhouseUI` (tokens + components), `WheelhouseShell` (all screens, `ShellModel*`, `SessionManager`, command bar, approvals UI, key routing registry), `Apps/Wheelhouse` (app, DaemonSupervisor, NSPanel controller, NSOpenPanel picker), `Apps/wheelhoused`, `Apps/wheelhouse-hook`, `Tools/fake-agent`.
- Contracts/decisions: `docs/contracts/{ipc,m2..m5,m4b}.md`, `docs/decisions/*`, `docs/spike-report.md`.
- Key invariants: app shortcuts are menu key equivalents (a disabled item still swallows its key, so nothing leaks into a focused terminal) driven by one `AppShortcut` registry; shortcuts follow focus (dock vs agent) via first responder; approvals are fail-open (any error → Claude's native prompt), exact byte-match Bash-only rules in `approval_rules`, wheelhoused reads rules per request, approve must echo the exact command, ⌥⌘↩ approves in a pane and ⌘↩ only inside the command bar (0.35 s arming); bypass-permissions mode is never default and never persisted; empty sessions (hooks proven, default title, no prompt) auto-discard on close; destructive confirms use `ConfirmSheet` (↩ = Cancel).

## Fixed today (all committed, live in prod build)
Session-id hijack by child claude processes (rename tracking), finished sessions staying `done` after quit, terminal keys (Shift+Tab under kitty protocol, Option as Alt), drag and drop onto terminals, flat newest-first project timeline (no "parallel" grouping), Codex/Pi first-prompt argv, destructive confirm legibility, repo-first new-project flow, todo run/project picker, M5 review fixes.

## Open items / backlog (none started; user approval needed)
1. **Onboarding flow**: suggest repos from Claude/Codex/Pi history, detect installed agents, and **install Claude hooks itself with consent** (user dislikes copy/paste; they asked me once to edit `~/.claude/settings.json` by hand — done, backups `settings.json.bak-before-*`; the orc hooks were removed at their request). Policy: merge, never overwrite, backup, show the diff, offer uninstall. See memory `onboarding-flow`, `hooks-install-global`.
2. **Import existing sessions** (Claude ~987 transcripts, Codex ~35, Pi ~4 on this machine; preview before import; dedupe on `(agent, agent_session_id)`): memory `import-existing-sessions`.
3. **Throwaway sessions** via a reserved non-git "Scratch" project (no schema change): memory `throwaway-sessions`.
4. **Worktree/PR gaps**: PR list is scoped to the project's stored branch with `--limit 10` (show "+N more", follow the worktree's current branch); show other worktrees of the repo; fetch before creating a worktree and base on `origin/<default>`; "N behind origin/main" + "Update from main". New worktrees have no upstream, so plain `git pull` fails until `git push -u`.
5. **Child-process events**: a second claude process inside a tab still reports state into that tab (e.g. its "done" can flip the tab). The session id is now bound to the first id only.
6. Drag-drop follow-ups: drop highlight, dropping a folder on the sidebar to start a project.
7. Known gaps: no exit codes from Ghostty on macOS; no IME; status bar lacks model/tokens/cost; Archive view keyboard/↩-default behaviours and ConfirmSheet key defaults unverified by eye; M5 command-bar open latency (<50 ms) never measured live; command-bar NSPanel look unverified.
8. **Rename Helm → Wheelhouse**: done 2026-12-01 (code and repo). The installed /Applications app and its data dir still use the old Helm names until migrated (docs/development.md).
9. Open decisions awaiting the user: ad-hoc re-signing of helper binaries (`docs/decisions/m3-helper-signing.md`; it is not release signing), worktree default location (sibling folder, accepted for now).

## Immediate next steps for the new session
1. Ask the user for M5 feedback (command bar, approval bar, rules sheet) and fix.
2. Then confirm what they want next: M6 Reader, or onboarding/import first.
3. Keep PROGRESS.md and this file current; update memory notes as decisions change.


## Update 2026-12-10
- User decided: reader full mode as a centre tab is deferred, keep the M6 overlay as built (see PROGRESS.md, contracts/m6.md). M-T throwaway sessions is in progress (contracts/mt.md, answers appended). Prod app and hooks were migrated from Helm to Wheelhouse paths today.
