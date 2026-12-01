<p align="center">
  <img src="design/logo/wheelhouse.png" alt="Wheelhouse" width="96">
</p>

<h1 align="center">Wheelhouse</h1>

<p align="center">
  A native macOS app that runs many AI coding-agent sessions, organized by <em>what you're working on</em>, not by terminal window.
</p>

> **Status: personal tool, pre-release.** Milestones M-S through M6 are built (see [PROGRESS.md](PROGRESS.md)). It is used daily by its author, but it is not signed or notarized, there is no installer, and parts are unverified by eye. Expect rough edges. Formerly named **Helm**.

![Wheelhouse main window](design/1-main.png)

*Design frame for the main window. The frames in [`design/`](design/) are the visual source of truth; the app is compared against them with snapshot tests.*

---

## Why this exists

If you run Claude Code (or Codex, or Pi) across many repos, terminals and tabs organize your sessions by **window**. You think in terms of **the thing you're working on**: "the Bio-KYC retry flow", "the onboarding bugfix". Meanwhile:

- A session that is **waiting on you** (a permission prompt, a question) is buried in some tab you forgot about.
- Old sessions are lost, and there is no way to say "resume what I was doing on this feature on Tuesday".
- Todos, agent memory and plans live in unrelated tools.

Wheelhouse fixes the organization, not the agent. The center pane is the agent's **own native TUI** in a real terminal surface. Wheelhouse only frames it: projects, tabs, splits, live status, one-key approvals and a reader pane. See [docs/why.md](docs/why.md) for the full reasoning.

## Mental model

```
Repo ──▶ Project ──▶ Session
         (one git worktree + branch,      (one agent run: Claude Code,
          spans many sessions over days)   Codex or Pi; several can run in parallel)
```

| Term | Meaning |
|---|---|
| **Repo** | A git repository on disk. |
| **Project** | A unit of work in one repo. Owns **one git worktree and branch**. A repo can have hundreds; you actively work on a handful. |
| **Session** | One agent run inside a project. A project can have several, including parallel ones. |
| **Todo** | A captured task not yet started, optionally tied to a repo or project. |

## Features

**Attention first**
- **Needs-you strip** in the sidebar: every session waiting on you, with the reason ("Permission · `./gradlew :payments:test`"). Jump with <kbd>⌘U</kbd>.
- **Session state glyphs** that never rely on color alone: working (pulsing dot), waiting (accent diamond, the only filled-accent glyph), done, idle, error. Every glyph has a VoiceOver label.
- The sidebar shows only **live** projects; everything else sits behind a searchable **Archive**.

**Real terminals, not chat bubbles**
- Embedded [Ghostty](https://ghostty.org) (libghostty, Metal) renders each agent's native TUI. No chrome inside it.
- Tabs, tmux-style splits (<kbd>⌘\\</kbd>), and a **terminal dock** (<kbd>⌘J</kbd>) with shell tabs scoped to the project.
- App shortcuts are intercepted before the terminal sees them, even while a terminal has focus. Every shortcut has a test.
- Drag files, images or text onto a pane to paste shell-escaped paths (never a trailing newline).

**Projects and git worktrees**
- Create a project from a repo and Wheelhouse makes the worktree and branch. Archive and resume projects, with the worktree kept.
- Project view: a day-grouped timeline of sessions, linked todos, pull requests (via optional `gh`), links to plan/ADR docs.
- New-session picker detects installed agents. A "bypass permissions" launch exists but is **never the default and never remembered**.

**One-key approvals (fail-open by design)**
- For a Claude Code permission request, Wheelhouse can show an inline **Approve** bar with the full command. It only offers approve for a command that **exactly matches** an allowlist rule you created ("Always allow this exact command").
- If anything is wrong (daemon down, timeout, unknown command, malformed reply), the request **falls through to Claude's native prompt**. A broken Wheelhouse never blocks or auto-approves an agent.

**Command bar**
- <kbd>⌘K</kbd>: fuzzy jump to projects and sessions, add todos, start projects or sessions, review or approve what needs you.

**Reader pane**
- Read plans, code, diffs, images and HTML beside the agent. <kbd>⌘</kbd>-click a path or URL in the terminal to open it. Markdown with outline and a 600 px reading measure, code with line numbers and `:line` scroll, unified diffs, a locked-down HTML preview. Live-reloads when the file changes. No network access.

**Looks and accessibility**
- Dark and light themes from one token table ([`design/tokens.json`](design/tokens.json)); 4.5:1 contrast checked in tests; Reduce Motion respected; keyboard-first throughout.

<p align="center">
  <img src="design/8-project.png" alt="Project view" width="49%">
  <img src="design/3-palette.png" alt="Command bar" width="49%">
</p>

## Keyboard shortcuts

| Key | Action |
|---|---|
| <kbd>⌘K</kbd> | Command bar |
| <kbd>⌘B</kbd> / <kbd>⌥⌘B</kbd> | Toggle sidebar (rail) / reader |
| <kbd>⌘J</kbd> | Toggle terminal dock (moves focus in and out) |
| <kbd>⌘\\</kbd> | Split the center pane |
| <kbd>⌘T</kbd> / <kbd>⌘N</kbd> | New session / new project |
| <kbd>⌘U</kbd> | Jump to next Needs-you item |
| <kbd>⌘1</kbd>–<kbd>⌘9</kbd> | Focus pane or tab *n* (follows focus: dock vs agent) |
| <kbd>⇧⌘↩</kbd> | Cycle reader size (side, focus, full) |
| <kbd>⌥⌘↩</kbd> | Approve the pending command in the focused pane |
| <kbd>⌘↩</kbd> (command bar) | Approve an allowlisted row (0.35 s arming delay) |

The full table lives in [WHEELHOUSE_PLAN.md §3.7](WHEELHOUSE_PLAN.md).

## How it works, in one picture

```
agent in a PTY owned by Wheelhouse.app   (env WHEELHOUSE_SESSION_ID=<uuid>)
   └─ hook ▶ wheelhouse-hook ─(unix socket 0600)▶ wheelhoused ▶ SQLite (sessions, events)
                                                   │  └─ push ▶ Wheelhouse.app UI (live)
                                   approval ◀──────┘  ◀─ approve/deny ─ Wheelhouse.app
```

- **Wheelhouse.app**: SwiftUI shell; owns the PTYs and the UI.
- **wheelhoused**: tiny supervised daemon; the single writer of session state. Derives state from agent hook events and brokers approvals.
- **wheelhouse-hook**: a CLI the agent's hooks invoke. Starts in about 5-9 ms, forwards the event and exits.

Details: [docs/architecture.md](docs/architecture.md).

## Requirements

- macOS 14 or later, Apple Silicon (the GhosttyKit build is arm64 only today)
- Xcode with the Swift 6 toolchain and the **Metal Toolchain** component (`xcodebuild -downloadComponent MetalToolchain`)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- [Zig](https://ziglang.org) 0.17.x to build libghostty (`brew install zig`)
- Optional: [`gh`](https://cli.github.com) for pull-request lists; the agents you want to run (`claude`, `codex`, `pi`)

## Build and run

```sh
git clone --recurse-submodules https://github.com/sanchitkalra/wheelhouse-app
cd wheelhouse-app

make ghosttykit     # one time: builds GhosttyKit.xcframework from the pinned Ghostty commit (slow)
make bootstrap      # generates Wheelhouse.xcodeproj from project.yml
make build          # Debug build into .build/xcode
open .build/xcode/Build/Products/Debug/Wheelhouse.app
```

Other targets: `make test` (per-package `swift test`, 10-minute timeout each), `make snapshots` (render UI frames to `artifacts/snapshots/`), `make test-ui` (XCUITest, needs a GUI session with Accessibility permission). Full workflow and gotchas: [docs/development.md](docs/development.md).

### Hooks

Wheelhouse learns session state from Claude Code hooks. The app shows the exact snippet (with the absolute path of the bundled `wheelhouse-hook`) in a sheet. Wheelhouse **never writes to `~/.claude` itself**; you apply the snippet. An onboarding flow that installs hooks with your consent (merge, backup, diff, uninstall) is on the backlog.

## Repository layout

```
Apps/
  Wheelhouse/         SwiftUI app: wiring, daemon supervisor, NSPanel host, pickers
  wheelhoused/        background daemon
  wheelhouse-hook/    CLI invoked by agent hooks
Packages/
  WheelhouseCore/     models, GRDB store + schema, git/worktree + project services, approval rules
  WheelhouseIPC/      Codable socket protocol, client, server, daemon engine
  WheelhouseAgents/   AgentAdapter protocol, Claude adapter, launch-only Codex/Pi, install detection
  WheelhouseTerminal/ the only module that imports GhosttyKit
  WheelhouseUI/       design tokens and shared components
  WheelhouseReader/   WKWebView reader: models, bridge, web layer, vendored markdown-it + highlight.js
  WheelhouseShell/    every screen, ShellModel, command bar, approvals UI, key routing
Tools/fake-agent/     scripted fake agent for deterministic tests
Tests/                UI (XCUITest), fixtures
design/               design frames, logo, tokens.json
docs/                 architecture, how it's built, contracts, decisions, milestone notes
vendor/ghostty        pinned Ghostty submodule
```

## Documentation

| Doc | What's in it |
|---|---|
| [docs/why.md](docs/why.md) | The problem, principles, what we are building and deliberately not building |
| [docs/architecture.md](docs/architecture.md) | Processes, modules, data flow, state machine, approvals, data model, security |
| [docs/how-its-built.md](docs/how-its-built.md) | Toolchain, the multi-agent build process, testing strategy, history by milestone |
| [docs/development.md](docs/development.md) | Day-to-day commands, debugging, gotchas, migrating an old Helm install |
| [WHEELHOUSE_PLAN.md](WHEELHOUSE_PLAN.md) | The original build plan: source of truth for scope and behavior |
| [PROGRESS.md](PROGRESS.md) / [HANDOFF.md](HANDOFF.md) | Milestone log, backlog, and a handoff note for fresh sessions |
| [docs/contracts/](docs/contracts/) | Per-milestone interface contracts and the approved SQL schema |
| [docs/decisions/](docs/decisions/) | Short decision records and polish notes |

## Roadmap

Built: setup, spike, foundation, live sessions, projects and git, command bar and approvals, reader (usable build; several fixes pending, see PROGRESS.md).

Next and backlog (none promised): throwaway "Scratch" sessions, onboarding with hook installation, importing existing Claude/Codex/Pi history, a GitHub-style diff reviewer that sends comments back to the agent, a Codex hooks adapter, and an extension system (first idea: a Postgres viewer with foreign-key navigation). Post-v1 from the plan: semantic find, a Manager agent, Watchers, a PTY-owning daemon so sessions survive app quit.

## Non-goals

A terminal-emulator replacement; chat bubbles around agent output; dashboards or analytics; cloud sync; multi-user; Windows, Linux or iOS.

## Privacy and security notes

- No network calls from the app or the reader. The only network use in the project is vendoring two JS libraries once, recorded in `vendor.lock`.
- The daemon socket is mode `0600` in a `0700` directory. Logs never contain command output or file contents.
- Approval matching is exact-bytes on the command, Bash only, never prefix-based.
- Ghostty loads your own `~/.config/ghostty`, so terminals inherit your Ghostty settings.

## License

No license has been chosen yet, which means all rights are reserved by default. The Ghostty submodule and the vendored JavaScript keep their own licenses (see `vendor/` and `Packages/WheelhouseReader/Sources/WheelhouseReader/Resources/web/vendor/LICENSE-*`).

## Acknowledgements

[Ghostty](https://github.com/ghostty-org/ghostty) / libghostty for the terminal, [GRDB](https://github.com/groue/GRDB.swift) for SQLite, [markdown-it](https://github.com/markdown-it/markdown-it) and [highlight.js](https://highlightjs.org) for the reader, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).
