# What we're building, and why

## The problem

One person, many repos, many agent sessions at once (Claude Code first; Codex and Pi too). Terminals and tabs organize those sessions by **window**. The way the work is actually thought about is by **unit of work**: "the Bio-KYC retry flow", "the onboarding bugfix". The mismatch costs real time:

1. **Attention is lost.** A session blocked on a permission prompt or a question sits in a tab you forgot. Nothing surfaces it.
2. **History is lost.** Old sessions vanish into scrollback. "Resume what I was doing on this feature on Tuesday" has no answer.
3. **Context is scattered.** Todos, plans, branches and agent memory live in unrelated tools.

## The idea

Organize by **Repo → Project → Session**, and make **attention the primary organizing signal**.

- A **project** is the unit you think in. It owns exactly one git worktree and branch, and it spans many sessions over days.
- A **session** is one agent run inside a project.
- The sidebar's top strip is **Needs you**: every session waiting on you, with the reason, one keystroke away.

## Principles

These are decisions, not slogans. Each one has shown up as a concrete trade-off in the code.

| Principle | What it means in practice |
|---|---|
| **Don't restyle the agent.** | The center pane is the agent's own native TUI in a real terminal (embedded Ghostty). Wheelhouse adds tabs, status and splits *around* it. No chat bubbles, no chrome inside the terminal. This keeps every agent's own features working and avoids chasing their UI changes. |
| **Attention over everything.** | State is shown by shape *and* color (never color alone). The accent color is reserved for "needs you". The sidebar shows only live projects so nothing needs scrolling to find. |
| **Keyboard-first, calm.** | Everything is reachable by keyboard. When in doubt, remove an element. No dashboards, analytics, onboarding wizards or settings screens. |
| **A broken Wheelhouse must never hurt the agent.** | Approvals are **fail-open**: any error, timeout or doubt falls through to the agent's own native prompt. Wheelhouse can never block an agent, and never auto-approves on failure. |
| **Exact, not clever, for anything that approves.** | Allowlist matching is byte-exact on the command, Bash only. `./gradlew :payments:test` must never also approve `./gradlew anyOtherTask`. |
| **Nothing global without consent.** | Wheelhouse never writes to `~/.claude` or other global agent config on its own. It shows the change; the user applies it (an onboarding flow that does it with consent, a diff and a backup is planned). |
| **Local and private.** | No network calls from the app or reader. Logs never contain command output or file contents. |
| **Contracts before code.** | Modules talk through protocols and written contracts (`docs/contracts/`). Only `WheelhouseTerminal` knows about GhosttyKit. |

## What's in scope

**v1 (built or in progress):** three-pane window; sidebar with Needs-you strip and Projects/Todos; session tabs, splits and a terminal dock; live session state from Claude Code hooks; project view; git worktrees; command bar; one-key approvals; reader pane (markdown, code, diffs, images); dark and light themes.

**Post-v1 (designed for, not built):** semantic `find:` search; a **Manager** agent that takes a free-form task, scopes it and proposes where it belongs; **Watchers** (an agent run on a webhook, alert or cron, tied to a repo); Codex and Pi hook adapters; cross-agent memory; a PTY-owning daemon so sessions survive quitting the app.

**Backlog from daily use:** throwaway "Scratch" sessions outside any project; onboarding that installs hooks with consent; importing existing Claude/Codex/Pi history as resumable sessions; a GitHub-style diff reviewer whose comments go straight back to the agent; an extension system (first idea: a Postgres viewer with foreign-key navigation plus an AWS/DynamoDB extension linked by typed links the host brokers).

## Non-goals

- Replacing your terminal emulator.
- Wrapping agent output in a chat UI.
- Dashboards, analytics, usage reports.
- Cloud sync or multiple users.
- Windows, Linux or iOS.

## Why these technical bets

The plan identified three risky bets and proved them in a spike before building anything else (see [spike-report.md](spike-report.md)):

1. **Embedding a real terminal.** libghostty is not a versioned API, so it is built from a **pinned commit** and wrapped behind a Wheelhouse-owned boundary. Result: it works, with typing, 6 simultaneous panes and app shortcuts that beat a focused terminal.
2. **Live state from agent hooks.** Claude Code hooks fire on session start, prompt submit, permission request, notification, stop and session end. A tiny CLI forwards them to a daemon. Measured: hook startup around 5-9 ms (target under 15), event to UI p50 1.7 ms.
3. **One-key approve.** A `PermissionRequest` hook can answer allow as JSON on stdout, or print nothing to leave the native prompt in place. That asymmetry is what makes fail-open approvals possible.

Why a separate daemon (`wheelhoused`) instead of the app doing it all: hooks must finish in milliseconds and keep working while the app is busy or restarting; one process is the **single writer** of session state, which avoids SQLite write contention and makes crash behavior simple.

Why SwiftUI plus a little AppKit: SwiftUI for nearly everything; AppKit only for the command-bar `NSPanel`, key routing, hosting the Ghostty `NSView`, and `WKWebView` for the reader.

Why SQLite (GRDB, WAL): local, transactional, inspectable, and todos must never be lost.

## Where the details live

- Behavior and UI spec: [`WHEELHOUSE_PLAN.md`](../WHEELHOUSE_PLAN.md) (behavior) and [`design/`](../design) (visuals; the design frames win on looks, the plan wins on behavior).
- How the system fits together: [architecture.md](architecture.md).
- How it was built: [how-its-built.md](how-its-built.md).
