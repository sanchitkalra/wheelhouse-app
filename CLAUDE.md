# Wheelhouse
Native macOS (SwiftUI) agent-session orchestrator (formerly "Helm"). Hierarchy: **Repo → Project → Session**; a project owns one git worktree + branch. Behavior spec: WHEELHOUSE_PLAN.md — read it first. Docs index: docs/README.md. Fresh session? Read HANDOFF.md and PROGRESS.md next.

## Commands
make bootstrap | build | test | snapshots | lint | ghosttykit | test-real | soak
(`lint`, `test-real`, `soak` are placeholders. `make test` has a 10-minute per-package timeout. `make test-ui` needs a GUI session.)

## Conventions
- Swift 6 toolchain, macOS 14+, SwiftUI + Observation. AppKit only where WHEELHOUSE_PLAN.md §4.1 allows.
- No force-unwraps or `try!` outside tests. No hard-coded colors or fonts: use WheelhouseUI tokens (CSS in the reader too).
- Modules talk through protocols in docs/contracts/. Never import GhosttyKit outside WheelhouseTerminal.
- Files under ~300 lines; views small and composable; no business logic in views.
- Every state/shortcut/glyph has a test. UI work ends with `make snapshots` and a comparison to design/.
- Commit small, message = what + why. Never leave main red.

## Guardrails
See WHEELHOUSE_PLAN.md §11. Never touch ~/.claude, sign/publish/push, or add dependencies without asking. Schema v1 is user-approved: don't change it; new SQL must be surfaced for review first.

## Architecture in brief (details: docs/architecture.md)
- Three processes: `Wheelhouse.app` (UI, owns PTYs) · `wheelhoused` (single writer of session state, brokers approvals) · `wheelhouse-hook` (CLI run by agent hooks, <15 ms, imports only Darwin).
- Flow: agent hook → `wheelhouse-hook` → unix socket (0600) → `wheelhoused` → SQLite (WAL) → push to the UI. Hooks without `WHEELHOUSE_SESSION_ID` exit silently.
- Modules: WheelhouseCore (models, GRDB, git, approvals) · WheelhouseIPC (protocol + daemon engine) · WheelhouseAgents (adapters) · WheelhouseTerminal (only GhosttyKit importer) · WheelhouseUI (tokens, components) · WheelhouseReader (WKWebView reader) · WheelhouseShell (all screens, ShellModel, command bar, key routing).
- Session state priority: waiting > error > working > done > idle. Never convey state by color alone.

## Invariants — do not break
- **Approvals are fail-open.** Any error, timeout or doubt → the hook prints nothing and exits 0 so the agent's native prompt decides. Never auto-approve on failure. Matching is byte-exact, Bash only, never prefix. Approve must echo the exact command the user saw. One decision per request.
- **App shortcuts are menu key equivalents** driven by one `AppShortcut` registry; a disabled item still swallows its key, so nothing leaks into a focused terminal. Shortcuts follow focus (dock vs agent).
- Bypass-permissions launches are never default and never persisted.
- Destructive confirms use `ConfirmSheet` (↩ never confirms a destructive action).
- Empty sessions (hooks proven, default title, no prompt) auto-discard on close in one transaction.
- Reader: no network, no auto-open on agent edits, reference-counted file grants, git diffs use `--no-ext-diff --no-textconv`.
- Logs never contain command output or file contents.

## Gotchas
- Embedded helpers must be `rm`'d, copied and ad-hoc re-signed in the build phase, or the kernel kills them at launch.
- Launching the app from inside a Claude session leaks `CLAUDE_*` env into children (stripped at startup).
- `ImageRenderer` can't draw TextField/ScrollView: snapshot views switch to a static layout under `wheelhouseFreezeMotion`.
- SwiftUI sheets and key equivalents can't be driven from the test harness.
- Debug runs use `wheelhouse-debug.sqlite`; never run tests or agents against the user's real DB, `~/.claude`, or `/Applications` install.
- The user's live install still uses the old Helm paths until migrated (docs/development.md).

## Workflow
Lead orchestrates subagents per WHEELHOUSE_PLAN.md §8 (definitions in .claude/agents/: architect, implementer, test-engineer, reviewer, ui-polisher). Disjoint file ownership; Package.swift, project.yml, Makefile, CLAUDE.md, PROGRESS.md and the plan are lead-only. Subagents never run git or ask the user questions. Per milestone: contract → seam commit → parallel build + tests from the contract → review → polish → close. Update PROGRESS.md at the end of every milestone. Don't start a new milestone without the user's go-ahead.

## Git and publishing
Remote: github.com/sanchitkalra/wheelhouse-app (public, personal account `sanchitkalra`; the work account `sanchitkalra-salaryse` must not be used for this repo). Use `GH_TOKEN=$(gh auth token --user sanchitkalra)` for gh and pushes. Repo-local git identity is the personal noreply address. Keep employer names, work emails and customer data out of fixtures, docs and commits. Pushing needs the user's explicit OK each time.
