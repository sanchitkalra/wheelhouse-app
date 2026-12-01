# Architecture

This is the as-built overview. The behavior spec is [`WHEELHOUSE_PLAN.md`](../WHEELHOUSE_PLAN.md); precise interfaces are in [`docs/contracts/`](contracts/). Where this document and a contract disagree, the contract (and the code) win.

## 1. Processes

Three executables, one SQLite file, one Unix socket.

```
┌────────────────────────── Wheelhouse.app (SwiftUI) ──────────────────────────┐
│  owns the PTYs and the UI; creates the session row; injects                  │
│  WHEELHOUSE_SESSION_ID into the agent's environment                           │
│                                                                               │
│   ┌ agent (claude / codex / pi) in a Ghostty surface ┐                        │
│   │   hooks ──▶ wheelhouse-hook (CLI, ~5-9 ms)       │                        │
│   └──────────────────────────────────────────────────┘                        │
└───────────────┬───────────────────────────────────────────────▲───────────────┘
                │ unix socket (0600), one JSON object per line   │ push: stateChanged,
                ▼                                                │ approvalPending, ...
          ┌──────────────── wheelhoused ────────────────┐       │
          │ derives session state, brokers approvals,    ├───────┘
          │ single writer of state tables                │
          └──────────────────────┬───────────────────────┘
                                 ▼
                 SQLite (WAL): sessions, session_events, pending_approvals, ...
```

| Process | Role | Notes |
|---|---|---|
| **Wheelhouse.app** | UI, PTY ownership, git/worktree operations, writes projects/todos/rules | Launches `wheelhoused` as a supervised child and reconnects if it dies. In v1, quitting the app ends its sessions; they return as "Not running — Resume" (`claude --resume`). |
| **wheelhoused** | Receives hook events, derives session state, pushes updates, runs approvals | Single writer of `sessions.state`, `session_events`, `pending_approvals`. Reads approval rules fresh on every request. Orphan-safe: it exits if its parent app is gone. |
| **wheelhouse-hook** | Tiny CLI the agent's hooks run; stdin = event JSON | No `WHEELHOUSE_SESSION_ID` means exit 0 silently, so foreign Claude sessions are untouched. Fire-and-forget for every event except a permission request. |

The helpers ship inside the app bundle (`Contents/Helpers/`) and are re-signed (ad hoc) in a build phase.

## 2. Modules

```
Apps/Wheelhouse  (wiring, DaemonSupervisor, NSPanel host, pickers)
   └─ WheelhouseShell  (all screens, ShellModel, command bar, approvals UI, key routing)
        ├─ WheelhouseCore      models, GRDB store, git, approvals   (only third-party dep: GRDB)
        ├─ WheelhouseUI        tokens and shared components
        ├─ WheelhouseAgents    adapters, install detection
        ├─ WheelhouseReader    WKWebView reader
        └─ WheelhouseTerminal  the ONLY module that imports GhosttyKit

WheelhouseIPC (socket protocol + WheelhouseDaemon engine) is used by the app and by Apps/wheelhoused.
Apps/wheelhouse-hook imports only Darwin, to start fast.
```

| Package | Responsibility |
|---|---|
| `WheelhouseCore` | Domain models; GRDB store and migrations (schema v1); sidebar snapshot; `GitWorktree` (arg-array calls to `/usr/bin/git`, no `--force`, absolute paths after `--`); `ProjectService`; doc-link detection; optional `gh` PR lookup; approval rules and the command sanitizer. |
| `WheelhouseIPC` | The socket protocol (`Message`), `Server`/`Client`/`Connection`, and the daemon engine in `WheelhouseDaemon` (state machine, approvals, `SessionSink` persistence). |
| `WheelhouseAgents` | `AgentAdapter` protocol; `ClaudeCodeAdapter` (hooks, launch/resume argv); launch-only adapters for Codex and Pi; installed-agent detection. |
| `WheelhouseTerminal` | Wraps GhosttyKit: surface view, key and mouse handling, clipboard, drag-and-drop text, theming, link events (`TerminalLink`). Compiles in Swift 5 language mode because of C callbacks. |
| `WheelhouseUI` | Design tokens (`Tokens.swift`, mirrored by `design/tokens.json`), state glyphs and shared components, snapshot helpers. No hard-coded colors or fonts anywhere else. |
| `WheelhouseReader` | Reader model (tabs, size machine, file grants, FSEvents watcher), the host-to-web bridge, and the web layer with vendored markdown-it and highlight.js. |
| `WheelhouseShell` | Every screen and `ShellModel` (split into `ShellModel+*.swift` extensions), `SessionManager`, command bar, approval bar, `AppShortcut` registry and key routing. |

Rules: modules talk through protocols and the written contracts; files stay under about 300 lines; views stay small and hold no business logic.

## 3. Session state

State is derived from Claude Code hook events by `wheelhoused`:

| Hook event | Normalized event | State |
|---|---|---|
| SessionStart | `sessionStarted` | idle |
| UserPromptSubmit | `working` | working |
| PermissionRequest | `needsPermission` | **waiting** |
| Notification (`permission_prompt`, `elicitation_dialog`) | `needsInput` | waiting (`idle_prompt` is ignored) |
| Stop | `turnFinished` | done |
| PostToolUse (Edit/Write) | `fileEdited` | no change |
| SessionEnd | `sessionEnded` | idle (error if reason is `error`) |

Summary priority across several sessions: **waiting > error > working > done > idle**. The sidebar row shows one glyph (the highest priority) and a number only when two or more sessions need you.

Only six events are subscribed on purpose: hooks spawn a process per call, and subscribing to every tool call would slow the agent. Unknown events are ignored (hook schemas drift across Claude Code versions). Events for session ids that have no row are ignored entirely. Persisted event payloads never contain tool output or file contents.

Codex and Pi are launch-only for now (no hooks), so their state stays idle.

## 4. Approvals (the safety-critical path)

```
PermissionRequest ─▶ wheelhouse-hook ─approvalRequest─▶ wheelhoused
                                                          │
          exact-match rule in approval_rules? ── no ──────▶ fallthrough (native prompt)
                              │ yes
                              ▼
        write pending_approvals row ─▶ push approvalPending to the UI
        hook BLOCKS (≤ ~30 s) ◀── approve(command) / deny / timeout / superseded
                              │
              allow ─▶ hook prints {"hookSpecificOutput":{...,"decision":{"behavior":"allow"}}}
              anything else ─▶ hook prints nothing, exit 0  (native prompt appears)
```

Invariants (each has tests):

- **Fail-open.** Daemon unreachable, malformed reply, EOF, timeout, DB error: the hook prints nothing and exits 0. Claude's own prompt decides.
- **Exact match.** Rules are `Bash` + `exact` byte comparison. No prefix matching, and hidden or default-ignorable Unicode characters are rejected by the sanitizer.
- **Approve must echo the command.** The UI sends the exact text the user saw; a mismatch is ignored and answered `stale`.
- **One decision per request** (single-winner): approved, dismissed, timeout, hookGone, superseded, revoked. A newer request, a new prompt, Stop or SessionEnd supersedes a pending one. Rules are re-checked before an approval is applied, so a revoked rule cannot approve.
- **Deny is not a deny.** It maps to fallthrough; there is no auto-deny.
- **Keys:** <kbd>⌥⌘↩</kbd> approves in a focused pane; <kbd>⌘↩</kbd> approves only inside the command bar, after a 0.35 s arming delay so you cannot approve something you have not seen.
- **Logging:** a 0600 log with hashes, pruned after 30 days; never command output.
- **Bypass-permissions launches** are never default, never remembered, and show a shield on the tab.

Full wire protocol: [`contracts/ipc.md`](contracts/ipc.md).

## 5. Data model

SQLite in WAL mode at `~/Library/Application Support/Wheelhouse/wheelhouse.sqlite`. Schema v1 was approved by the user and is **not to be changed casually**; migrations are forward-only, timestamps are unix seconds UTC, every foreign key is indexed. The authoritative SQL is [`contracts/schema-v1.sql`](contracts/schema-v1.sql).

```
repos ◀── projects ◀── sessions ◀── session_events
  ▲           ▲            ▲  (parent_session_id self-ref)
  └─ todos ───┘            └── pending_approvals
approval_rules  (standalone)
```

| Table | Notes |
|---|---|
| `repos` | `path` unique. Linked worktrees fold into their main repo. |
| `projects` | `status` live or archived; one `branch` and `worktree_path`; `plan_path` for a linked plan. |
| `sessions` | `agent` claude/codex/pi/other; unique `(agent, agent_session_id)` when set; `state` plus `state_reason`; `ended_at` is set by the app, never by the daemon. |
| `session_events` | Append-only history per session. |
| `todos` | Optionally linked to a repo and a project. |
| `approval_rules` | `(tool, pattern_kind, pattern)` unique; v1 uses `Bash` + `exact`. |
| `pending_approvals` | Rows unresolved at daemon start are expired, never replayed. |

Two writers share the file, which is why it uses WAL plus a busy timeout and why `wheelhoused` is the single writer for the state tables. Tests use throwaway databases only.

## 6. Terminal layer

`WheelhouseTerminal` embeds libghostty (built from the commit in `vendor/GHOSTTY_PIN` into `GhosttyKit.xcframework`). Points that matter:

- **Key routing.** The terminal consumes keystrokes, so `TerminalSurfaceView.performKeyEquivalent` offers command-key events to the **main menu first**. Every app shortcut is a menu key equivalent driven by one `AppShortcut` registry; a disabled menu item still swallows its key, so shortcuts never leak into a focused terminal. Shortcuts then **follow focus**: with the dock focused, <kbd>⌘T</kbd> opens a shell; with an agent focused it opens an agent.
- **Colors** come from the UI tokens and re-theme on appearance change.
- **Mouse capture.** Claude Code turns mouse reporting on, and then plain <kbd>⌘</kbd>-click finds no link. A real-surface test established that <kbd>⌘</kbd>+<kbd>⇧</kbd> does; the app adds Shift for mouse events only when Ghostty reports the mouse captured (plain shells are unchanged). See [`decisions/m6-ghostty-link-detection.md`](decisions/m6-ghostty-link-detection.md).
- **Known gaps:** no `NSTextInputClient` (so no IME or dead-key composition), no exit codes from Ghostty on macOS, and Ghostty loads the user's own `~/.config/ghostty`.

## 7. Reader

A `WKWebView` pane with its own model in `WheelhouseReader`:

- **Content kinds:** markdown (outline, 600 px measure), code (line numbers, `:line` scroll), unified diff vs base, images, locked-down HTML preview with a Source toggle, and an "Open in default app" fallback.
- **Opening:** <kbd>⌘</kbd>-click on a terminal path or URL (Ghostty's own detection first). The reader does **not** auto-open on agent edits; open tabs live-reload through FSEvents and show an "editing" indicator.
- **Sizes:** side (380), focus (about 50%) and full; <kbd>⇧⌘↩</kbd> cycles.
- **Safety:** four independent no-network layers, sandboxed file reads through reference-counted per-project **file grants** (two projects can hold the same file; the last close revokes), git diffs with `--no-ext-diff --no-textconv`, no grants minted from agent-supplied paths. The JS libraries are vendored and pinned in `vendor.lock`; there is no CDN.
- **Bridge:** typed host and web messages. The seams for a future diff reviewer and extensions (tab `source`, bridge `ch`/`type`, `DiffAnchor`) exist but are unused.

## 8. UI structure

Three vertical panes: **sidebar** (260 px, collapses to a 48 px rail), **center** (session tabs and splits, terminal dock below), **reader** (380 px). Title bar 38 px, status bar 24 px. The sidebar has the Needs-you strip, a Projects/Todos switch, repo groups of live projects and an Archive entry. The center has a pinned Project tab, one tab per session, splits with 26 px label headers, and an inline approval bar. The command bar is a floating `NSPanel` (the only element with a shadow). Exact dimensions, glyphs and tokens: plan §3 and `design/tokens.json`.

Visual rules: shape and color for state (never color alone); accent reserved for "needs you"; 1 px hairlines; no gradients; motion at most 150 ms with the working pulse as the only continuous animation; Reduce Motion honored.

## 9. Security and privacy summary

| Concern | Measure |
|---|---|
| A broken or hostile Wheelhouse affecting an agent | Fail-open approvals; hook prints nothing on any error; never auto-approves. |
| Over-broad approval | Byte-exact, Bash-only rules; approve must echo the command. |
| Global config | Never written; hook snippet is shown, user applies it. |
| Socket | Mode 0600 in a 0700 directory. |
| Logs | No command output or file contents; hashes for approvals; 30-day prune. |
| Network | None from the app or reader. |
| Git on real repos | Argument arrays, no shell, no `--force`; destructive worktree actions only through an explicit, confirmed UI action. |
| Environment | `CLAUDE_*` variables are stripped at startup so launching from inside a Claude session does not leak identity into children. |

## 10. Known gaps

See the "Known gaps" and "NOT done" lists in [`PROGRESS.md`](../PROGRESS.md) for the current state. At the time of writing: no IME, no Ghostty exit codes, status bar lacks model and token counts, the XCUITest suite compiles but has not been run in a GUI session, the M6 reviewer pass and snapshot comparison are outstanding, and reader expansion to a proper center tab is not yet built.
