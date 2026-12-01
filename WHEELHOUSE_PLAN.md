# Wheelhouse — Build Plan

> A native macOS app (SwiftUI) that orchestrates many AI coding-agent sessions (Claude Code first; Codex and Pi later), organized by **what I'm working on** rather than by terminal window. One user, personal tool. Calm, fast, keyboard-first.
>
> **This file is the source of truth for scope and behavior.** Read all of it before writing code. Visual details come from the design canvas (see §1).

---

## 0. How to work (read first)

You are the **lead**. You plan, delegate to subagents (§8), integrate, and verify.

1. Work **milestone by milestone** (§7). Do not start milestone N+1 until N's acceptance checklist passes and you have reported to the user.
2. **Stop at every 🛑 GATE** and wait for the user. Batch your questions into one message.
3. **Keep scope tight.** If it isn't in the current milestone, don't build it. Park ideas in `docs/backlog.md`.
4. When this file and the design canvas disagree: **canvas wins on visuals, this file wins on behavior.**
5. Verify, don't assume. Anything marked *(verify)* concerns external tools (Claude Code hooks, GhosttyKit, `claude` CLI flags) that change between versions. Read the current docs or run the tool before coding against it, and record what you found in `docs/decisions/`.
6. Keep `PROGRESS.md` current: milestone status, what's done, what's next, open questions. Update it at the end of every milestone and whenever you stop.
7. Never take the actions in §11 (Guardrails) without asking.

---

## 1. Product in one page

### Problem
I run many agent sessions across many repos. Terminals and tabs organize them by *window*; I think in terms of *the thing I'm working on*. I also lose old sessions, and my todos, watchers and agent memory live in unrelated tools.

### Mental model (use these exact terms in code and UI)
| Term | Meaning |
|---|---|
| **Repo** | A git repository on disk. |
| **Project** | A unit of work in one repo ("Bio-KYC retry flow"). A repo can have hundreds; I actively work on ~5. A project owns **one git worktree + branch** and spans many sessions over days. |
| **Session** | One agent run (Claude Code / Codex / Pi) inside a project. A project can have several, including parallel ones. |
| **Todo** | A captured task not yet started. Optionally tagged with a repo. |
| **Watcher** | Tied to a repo; runs an agent on an event (webhook, Sentry alert, PR opened) or on a cron. Not a project. *(Post-v1)* |
| **Manager** | An agent that takes a free-form task, scopes it, and proposes: add to existing project / new project / todo / just build it. *(Post-v1)* |

Hierarchy: **Repo → Project → Session.**

### Design principles
- **Attention is the primary organizing signal.** Sessions waiting on me are always visible without hunting.
- **Don't restyle the agent.** The center pane is the agent's own native TUI in a terminal surface. Wheelhouse only frames it (tabs, status, splits).
- **Keyboard-first, calm, no clutter.** When in doubt, remove an element. No dashboards, analytics, onboarding wizards or settings screens.
- **Nothing needs scrolling to find.** The sidebar shows only *live* projects; the rest sit behind "Archive · N", which opens search.

### Design sources
- Canvas: https://claude.ai/artifact/SUdkkff3NTdkoiRu4Y7USV (8 frames)
- Exported frames in `design/` (user places them there): `1-main`, `2-split`, `3-palette`, `4-find`, `5-manager`, `6-focus`, `7-light`, `8-project` (PDF or PNG).
- Frames 4 and 5 (find / Manager) are **post-v1**; build everything else.

---

## 2. Scope

### v1 (build)
Three-pane window; sidebar (Needs-you strip, Projects/Todos tabs); session tabs, splits, terminal dock; live session state from Claude Code hooks; project view; git worktrees; command bar (jump, add todo, new project/session, approve); reader pane (markdown, code, diffs); dark + light themes; polish.

### Post-v1 (do NOT build yet, but don't block them)
Semantic `find:` search; Manager agent; Watchers; Codex and Pi adapters; cross-agent memory; PTY-owning daemon (sessions surviving app quit).

### Non-goals
Terminal-emulator replacement; chat bubbles around agent output; dashboards or analytics; cloud sync; multi-user; Windows/Linux/iOS.

---

## 3. UI specification

Dimensions are for a 1440×900 window and come from the canvas. Treat as defaults, not hard constants.

### 3.1 Layout: three vertical panes
```
┌ title bar 38px ────────────────────────────────────────────────────────┐
│ ● ● ●  [⌘B]  repo / project      [ Jump, find, or ask Manager  ⌘K ]  [dock][split][reader] │
├ sidebar 260 ┬ center (flex) ─────────────────────────┬ reader 380 ─────┤
│ Needs you   │ tabs 34: [Project][CC Impl ◆][CX Tests ●][+]│ file tabs 34   │
│ ─────────   │ ┌ session pane(s), native agent TUI ─────┐ │ path · updated │
│ Projects|Todos|Watchers │ split: 26px label headers + draggable divider │ markdown/code/diff │
│ repo ▾ 3 live│ └────────────────────────────────────────┘ │                │
│  project … ◆│ terminal dock ~30% height (⌘J), tabs 28px │                │
│ Archive · 143│                                            │                │
│ New project  Manager │                                    │                │
├ status bar 24px: repo · branch ↑n · agent·model · session·state ········· tokens·cost ┤
```
- **Sidebar**: 260px, resizable, collapsible (⌘B) to a 48px **rail** (see 3.3).
- **Reader**: default 380px (min ~320); expands to ~50% width ("focus read", ⇧⌘↩) with a ~600px reading measure; collapsible (⌥⌘B). **Collapsed by default while the Project tab is selected.** Auto-opens when the agent edits or references a file.
- **Terminal dock**: below the agent pane (not in the right pane), ~30% height, scoped to the session's working directory, multiple shell tabs.
- **Status bar** (muted): repo, branch with ahead count, agent·model, current session's state, token/cost. No "Needs you" item (it lives in the sidebar and rail only).

### 3.2 Session states (shape AND color, never color alone)
| State | Glyph | Color | Meaning |
|---|---|---|---|
| Working | filled dot, slow pulse (1.8s) | teal | agent running |
| Waiting on me | accent **diamond** | accent | permission prompt or question; the *only* filled-accent glyph |
| Done | muted check | gray | turn finished |
| Idle | hollow ring | gray | no activity |
| Errored | cross | red | failed |

Priority when summarizing several sessions: **waiting > error > working > done > idle.** Every glyph needs a text equivalent for VoiceOver ("Waiting on you").

### 3.3 Sidebar
- **Needs-you strip** (top, accent-tinted): up to 3 rows (project name, age, reason such as "Permission · ./gradlew :payments:test" or "Asked: keep the 3s ack timeout?"), then "+N more". Header shows the count and ⌘U.
- **Segmented control**: Projects · Todos · Watchers (with counts). Default Projects.
- **Projects**: repo group headers ("payments-service · 3 live", collapsible); under each, **only live projects**, one 26px row each: name, **one** state glyph (the highest-priority state across its sessions), a number **only if 2+ sessions need me**, relative time. Selecting a row must **not change its height**. Then a muted "Archive · N" row that opens search scoped to that repo.
- **Todos**: checklist rows (text, repo chip, age); "Add todo" row.
- **Watchers**: rows with trigger icon (cron/event), name, repo·trigger, last-run status. *(Post-v1 content; render empty state in v1.)*
- **Footer**: New project (⌘N), Manager (post-v1: hidden in v1).
- **Rail (collapsed)**: Needs-you badge button, section icons, then 2-letter project badges grouped by repo with a thin separator and a tiny repo label (`pay`, `onb`, `mob`), each with a small state-glyph overlay.

### 3.4 Center pane
- **Tab strip**: a pinned **Project** tab first (opens the project view), then one tab per session (agent chip `CC`/`CX`/`Pi`, short title, state glyph), then `+` (⌘T, choose agent).
- **Splits**: tmux-style, side by side; each pane has a 26px label header (agent chip, title, `subagent` label when applicable, shortcut hint) and a thin draggable divider. ⌘1–⌘9 focus pane (or tab) n.
- The agent TUI is rendered by GhosttyKit. **Do not add chrome inside it.**
- **Inline approval bar**: when a session has a pending approval (see §6), show a slim bar at the bottom of *that session's pane*: command preview, `Approve ⌘↩` (only if allowlisted) and `Review ↩`. The pane must never feel blocked.

### 3.5 Project view (Project tab)
Header: repo, Live/Archived badge (solid vs dashed outline), project name, branch + worktree path, created date, session count, links to PLAN.md / ADR. Actions: **New session ⌘T** (agent picker) and **Resume last ↩**; for archived projects the single action is **Resume project**. Body: timeline grouped by day (Today / Yesterday / weekday); each session is a card: time, agent chip, title, state glyph, duration, one-line summary; parallel sessions sit side by side. Right column: **Todos** (linked) and **Pull requests**. No Plans section (plans open from header links and the reader).

### 3.6 Command bar (⌘K)
Floating `NSPanel`, 640px wide, ~88px from the top, 10px radius, the only element with a shadow.
- **Input** + mode chips: `Actions` · `find:` · `Manager` (Tab cycles). In v1 only `Actions` exists; hide the others.
- **Needs you** section (all waiting sessions, 4 max then "+N more"). The selected permission row expands to show the **full command** in monospace (up to 3 lines) plus cwd. If the command matches the allowlist: tag `allowlisted` and hint `⌘↩ approve`. Otherwise hint `↩ review` (jumps to the session).
- **Actions**: Add todo · Jump to project (N live · M archived) · New project in `<repo>` · New session in `<project>` (agent options) · Create watcher *(post-v1, hide)*.
- **Recent**: one or two recent projects.
- Footer hints: ↑↓ navigate · ↩ open · ⌘\ open in split · esc.
- Typing filters actions and fuzzy-matches projects/sessions. No single-letter shortcuts in the list.

### 3.7 Shortcuts
| Key | Action |
|---|---|
| ⌘K | Command bar |
| ⌘B | Toggle sidebar / rail |
| ⌘J | Toggle terminal dock |
| ⌘\ | Split center pane (or "open in split" in the bar) |
| ⌥⌘B | Toggle reader |
| ⇧⌘↩ | Reader focus mode (≈50% width) |
| ⌘⇧O | Reader outline |
| ⌘T | New session in current project |
| ⌘N | New project |
| ⌘U | Jump to next Needs-you item |
| ⌘1–⌘9 | Focus pane/tab n |
| ⌘↩ (bar, allowlisted row) | Approve |
| ↩ (bar, any row) | Open / review |
| esc | Close bar |

**Key routing is critical:** the terminal surface consumes keystrokes. App-level shortcuts must be intercepted (`performKeyEquivalent` / menu key equivalents) *before* they reach the terminal. Add a test for every shortcut above while a terminal pane has focus.

### 3.8 Visual tokens (starting values from the canvas; the canvas is authoritative)
Fonts: UI = SF Pro Text 12.5px (system font; the mockups used Inter as a stand-in); Mono = JetBrains Mono 12.5px (bundle it; OFL license). Radii: window 8, panel 10, buttons 6, chips 4. 1px hairline borders, no gradients, no shadows except the command bar. Motion ≤150ms; the working pulse is the only continuous animation; honor Reduce Motion.

| Token | Dark | Light |
|---|---|---|
| chrome / bg | `#1b1c1f` | `#f3f3f4` / `#f6f6f7` |
| terminal bg | `#141517` | `#ffffff` |
| reader bg | `#17181a` | `#fcfcfc` |
| panel (bar) | `#202124` | `#ffffff` |
| hover | `#27282c` | `#e9e9eb` |
| selected | `#2c2d32` | `#e3e3e7` |
| border / strong | `#2a2b2f` / `#37383d` | `#e2e2e5` / `#d2d2d7` |
| text / secondary | `#e8e8ea` / `#b6b8be` | `#1c1d20` / `#44464c` |
| muted / muted-2 | `#8f9299` / `#5f6269` | `#686b72` / `#a3a6ac` |
| accent / accent-fg | `#a593ff` / `#c6bbff` | `#6b55e6` / `#5640d2` |
| accent bg / line | `rgba(165,147,255,.11)` / `.34` | `rgba(107,85,230,.08)` / `.34` |
| working | `#5cc4a6` | `#0f7f5f` |
| error | `#f2777a` | `#d23b3b` |

**Accent is reserved for "needs you."** Primary buttons are neutral filled (light on dark, dark on light). Put tokens in `WheelhouseUI/Tokens.swift` and `design/tokens.json`; no hard-coded colors elsewhere.

---

## 4. Architecture

### 4.1 Tech decisions
- **SwiftUI** for almost everything; **AppKit** only for: the command bar `NSPanel`, key routing, hosting the GhosttyKit surface (`NSView`), `WKWebView` for the reader.
- **Terminal**: **libghostty** via `GhosttyKit.xcframework`, built from a **pinned commit** in `vendor/ghostty` (Zig toolchain; `make ghosttykit`). The libghostty API is not versioned and can break: wrap it behind `WheelhouseTerminal`'s own protocol so the rest of the app never imports GhosttyKit. Reference (read for patterns, don't copy wholesale, check licenses): github.com/rsml/forge (MIT), and the "awesome-libghostty" list (Muxy, Mori, in0, moss, GraphCode).
- **macOS 14+**, Swift 6 toolchain, Observation (`@Observable`), structured concurrency. (User to confirm minimum OS; see §13.)
- **Storage**: SQLite via **GRDB** (WAL mode), in `~/Library/Application Support/Wheelhouse/wheelhouse.sqlite`.
- **Project generation**: **XcodeGen** (`project.yml`) so the Xcode project is text and agent-editable. Local Swift packages for modules.
- **Approved dependencies (v1)**: GRDB, XcodeGen (tooling), swift-argument-parser, swift-snapshot-testing (optional), markdown-it + highlight.js (vendored JS for the reader, no CDN, no network). **Ask before adding anything else.**

### 4.2 Repo layout
```
wheelhouse/
  CLAUDE.md  WHEELHOUSE_PLAN.md  PROGRESS.md  Makefile  project.yml
  .claude/agents/            # subagent definitions (Appendix B)
  design/                    # frames + tokens.json
  docs/{contracts,decisions,milestones}/  docs/backlog.md
  vendor/ghostty/            # pinned submodule
  Packages/
    WheelhouseCore/       models, GRDB store + migrations, state machine, allowlist
    WheelhouseIPC/        Codable socket protocol, client + server
    WheelhouseAgents/     AgentAdapter protocol, ClaudeCodeAdapter, recorded fixtures
    WheelhouseTerminal/   GhosttyKit wrapper, SwiftUI surface, split/dock layout model
    WheelhouseUI/         tokens, shared components (StateGlyph, KeyHint, Chip, Segmented…), snapshot helpers
  Apps/
    Wheelhouse/           SwiftUI app (shell, sidebar, project view, command bar, reader)
    wheelhoused/          background daemon (executable)
    wheelhouse-hook/      tiny CLI that agent hooks invoke
  Tools/fake-agent/ scripted fake agent (Appendix C)
  Tests/E2E/
```

### 4.3 Processes and data flow
```
agent (in a PTY owned by Wheelhouse.app, env WHEELHOUSE_SESSION_ID=<uuid>)
   └─ hook ─▶ wheelhouse-hook ─(unix socket)─▶ wheelhoused ──▶ SQLite (sessions.state, session_events)
                                          │  └─ push ─▶ Wheelhouse.app UI (live)
                          approval ◀──────┘  ◀─ approve/deny ─ Wheelhouse.app
```
- **Wheelhouse.app** owns PTYs (v1: if the app quits, sessions end; relaunch with the agent's own resume command). It creates the session row and injects `WHEELHOUSE_SESSION_ID` into the agent's environment so hook events can be correlated.
- **wheelhoused**: single writer of `sessions.state`, `session_events`, `pending_approvals`; receives events; derives state; pushes updates to the app over a Unix socket (`0600`, in the app-support dir). The app launches it as a child in v1 (LaunchAgent later, for watchers).
- **wheelhouse-hook**: invoked by the agent's hooks with the event JSON on stdin. It must start in **<15 ms**, read `WHEELHOUSE_SESSION_ID`, forward to wheelhoused, and **exit immediately** (fire-and-forget) — except for approval requests (§6).

---

## 5. Data model (surface this SQL for the user's review before it is first applied)

```sql
CREATE TABLE repos (
  id TEXT PRIMARY KEY, name TEXT NOT NULL, path TEXT NOT NULL UNIQUE, created_at INTEGER NOT NULL);

CREATE TABLE projects (
  id TEXT PRIMARY KEY, repo_id TEXT NOT NULL REFERENCES repos(id),
  name TEXT NOT NULL, branch TEXT, worktree_path TEXT,
  status TEXT NOT NULL CHECK (status IN ('live','archived')) DEFAULT 'live',
  plan_path TEXT, created_at INTEGER NOT NULL, last_active_at INTEGER NOT NULL);

CREATE TABLE sessions (
  id TEXT PRIMARY KEY, project_id TEXT NOT NULL REFERENCES projects(id),
  agent TEXT NOT NULL CHECK (agent IN ('claude','codex','pi','other')),
  title TEXT NOT NULL, agent_session_id TEXT, cwd TEXT NOT NULL,
  state TEXT NOT NULL CHECK (state IN ('working','waiting','done','idle','error')) DEFAULT 'idle',
  state_reason TEXT, parent_session_id TEXT REFERENCES sessions(id),
  summary TEXT, started_at INTEGER NOT NULL, ended_at INTEGER, last_event_at INTEGER);

CREATE TABLE session_events (
  id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL REFERENCES sessions(id),
  ts INTEGER NOT NULL, kind TEXT NOT NULL, payload_json TEXT);
CREATE INDEX idx_events_session ON session_events(session_id, ts);

CREATE TABLE todos (
  id TEXT PRIMARY KEY, repo_id TEXT REFERENCES repos(id), project_id TEXT REFERENCES projects(id),
  text TEXT NOT NULL, source TEXT, created_at INTEGER NOT NULL, done_at INTEGER);

CREATE TABLE approval_rules (
  id TEXT PRIMARY KEY, tool TEXT NOT NULL,
  pattern_kind TEXT NOT NULL CHECK (pattern_kind IN ('exact','glob')), pattern TEXT NOT NULL,
  created_at INTEGER NOT NULL);

CREATE TABLE pending_approvals (
  id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions(id),
  tool TEXT NOT NULL, command TEXT, cwd TEXT, created_at INTEGER NOT NULL,
  resolved_at INTEGER, decision TEXT CHECK (decision IN ('allow','deny','fallthrough')));

-- Post-v1: watchers, transcript_chunks (embeddings), manager_runs
```
Rules: migrations are versioned and forward-only; timestamps are unix seconds UTC; every foreign key is indexed; tests use throwaway databases only.

---

## 6. Agent integration

### 6.1 Adapter protocol (WheelhouseAgents)
```swift
protocol AgentAdapter {
  var id: AgentID { get }                      // .claude, .codex, .pi
  func launchCommand(for session: Session) -> LaunchSpec   // argv, env (incl. WHEELHOUSE_SESSION_ID), cwd
  func resumeCommand(for session: Session) -> LaunchSpec?
  func hookSnippet(wheelhouseHookPath: String) -> String         // shown to the user, never auto-installed
  func parse(event: Data) throws -> AgentEvent             // normalized event
}
enum AgentEvent {
  case sessionStarted(agentSessionID: String?)
  case working
  case needsPermission(tool: String, command: String?, cwd: String?)
  case needsInput(reason: String?)
  case turnFinished
  case fileEdited(path: String)
  case sessionEnded(error: Bool)
}
```

### 6.2 Claude Code mapping *(verify every name and field against the current hooks docs: https://code.claude.com/docs/en/hooks)*
| Claude Code event | → AgentEvent | → state |
|---|---|---|
| SessionStart | sessionStarted | idle |
| UserPromptSubmit | working | working |
| PermissionRequest | needsPermission | waiting |
| Notification (input/permission wait) | needsInput | waiting (reason from message text) |
| Stop | turnFinished | done |
| PostToolUse (matcher: Edit/Write) | fileEdited | (no change) |
| SessionEnd | sessionEnded | idle (error if exit failed) |

Do **not** subscribe to PreToolUse/PostToolUse for every tool: hooks spawn a process per call and would slow the agent. `UserPromptSubmit` already marks "working" until the next Stop/permission/notification.

Hook config is the user's to install. Wheelhouse shows the exact snippet (with the absolute path of `wheelhouse-hook` inside the app bundle) in a small sheet with **Copy** and **Verify** (Verify watches for a test event). Illustrative shape only — copy the real one from the docs:
```json
{ "hooks": {
  "SessionStart":     [{ "hooks": [{ "type": "command", "command": "/…/wheelhouse-hook" }] }],
  "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "/…/wheelhouse-hook" }] }],
  "PermissionRequest":[{ "hooks": [{ "type": "command", "command": "/…/wheelhouse-hook" }] }],
  "Notification":     [{ "hooks": [{ "type": "command", "command": "/…/wheelhouse-hook" }] }],
  "Stop":             [{ "hooks": [{ "type": "command", "command": "/…/wheelhouse-hook" }] }],
  "SessionEnd":       [{ "hooks": [{ "type": "command", "command": "/…/wheelhouse-hook" }] }]
} }
```
Resume: `claude --resume <agent_session_id>` *(verify)*. Transcripts (needed post-v1 for search) live under `~/.claude/projects/` as JSONL *(verify)*.

### 6.3 One-key approve (the highest-risk feature; proven in the Spike)
A `PermissionRequest` hook can answer **allow/deny** as JSON on stdout; printing nothing lets the native prompt appear *(verify exact output shape)*. Design:
1. `wheelhouse-hook` receives the request and asks wheelhoused. wheelhoused checks `approval_rules`.
2. **Not allowlisted:** reply "fallthrough" immediately → `wheelhouse-hook` prints nothing → the native prompt appears in the terminal. Wheelhouse shows the session as waiting with `↩ review`.
3. **Allowlisted:** wheelhoused creates a `pending_approval`; `wheelhouse-hook` **blocks** while Wheelhouse shows `⌘↩ approve` (command bar + the inline pane bar). Approve → `wheelhouse-hook` prints allow JSON. No answer within the timeout (default 30s, configurable; *verify the hook's own max blocking time*) → fallthrough to the native prompt.
4. **Allowlist matching is exact-command (or an explicit narrow glob), never prefix.** `./gradlew :payments:test --tests "*BioKycCallback*"` must not also approve `./gradlew anyOtherTask`. Rules are Wheelhouse's own config; optionally read Claude Code's permission rules later (ask first).
5. If wheelhoused is unreachable, `wheelhouse-hook` must fall through silently. **A broken Wheelhouse must never block or auto-approve an agent.**

---

## 7. Milestones

Each milestone: **Goal → Scope → Subagent split → Acceptance.** Run the loop in §8 for each. "make" targets are in Appendix D.

### M-S · Setup
**Goal:** a buildable skeleton. **Scope:** repo layout (§4.2), `project.yml`, empty packages, Makefile, `CLAUDE.md` (Appendix A), subagent files (Appendix B), `PROGRESS.md`, fake-agent stub, `design/` assets. **Acceptance:** `make bootstrap build test` passes on empty packages; the app launches a blank window.

### M1 · Spike 🛑 GATE — go/no-go
**Goal:** prove the three risky bets before building anything else.
**Scope:**
- (a) GhosttyKit builds from the pinned commit (`make ghosttykit`).
- (b) A SwiftUI window with one pane running `claude` (and `fake-agent`) in a chosen cwd: typing, paste, resize, scrollback, mouse, colors all right; **⌘K/⌘J/⌘B intercepted at app level while the terminal is focused**; 6 panes open at once.
- (c) Minimal `wheelhouse-hook` + `wheelhoused`: a state dot in the window changes from real Claude Code hook events.
- (d) Approval relay end to end (§6.3), including timeout fallthrough and "wheelhoused down" fallthrough.
- (e) Measure: `wheelhouse-hook` startup time, hook→UI latency, max hook blocking time, idle CPU with 6 panes.
**Deliverable:** `docs/spike-report.md` (findings, numbers, risks, recommendation: proceed / change approach). **Stop and report.**
**Subagents:** `implementer` ×2 in parallel (terminal surface | hook+daemon), `test-engineer` (fake-agent + hook fixtures), `reviewer`.

### M2 · Foundation
**Goal:** the static app shell, themed, driven by seed data.
**Scope:** WheelhouseCore store + migrations (§5, SQL reviewed by the user first); WheelhouseUI tokens + components (`StateGlyph`, `KeyHint`, `Chip`, `SegmentedTabs`, row types); app shell (title bar, 3 resizable/collapsible panes, rail, status bar); dark + light; a debug menu "Load sample data" that seeds the canvas's sample repos/projects (`payments-service`, `onboarding-api`, `mobile-app`).
**Acceptance:** snapshot parity with frame 1 (static) and frame 7 (light) at 1440×900; panes resize/collapse via shortcuts; layout state persists across launches; no hard-coded colors.
**Subagents:** `architect` (contracts), `implementer` ×3 (store | UI kit | shell), `test-engineer`, `ui-polisher`, `reviewer`.

### M3 · Live sessions
**Goal:** real sessions with live state.
**Scope:** `AgentAdapter` + `ClaudeCodeAdapter` (fixtures from real events); session lifecycle (create, start, resume, close); tabs, splits, terminal dock; wheelhoused integrated and launched by the app; state → sidebar glyphs, Needs-you strip, status bar; hooks sheet (snippet, Copy, Verify).
**Acceptance:** 3 real sessions in parallel in one project; all five states render correctly (use `fake-agent` for error); quit and relaunch → sessions listed and resumable; frame 2 parity.
**Subagents:** `implementer` ×3 (adapter+wheelhoused | tabs/splits/dock | sidebar live state), `test-engineer`, `ui-polisher`, `reviewer`.

### M4 · Projects & git
**Goal:** projects are first-class.
**Scope:** project CRUD; `GitWorktree` service (create worktree + branch, detect conflicts, archive/unarchive); New project flow (name → repo → worktree); project view (§3.5); todos CRUD in the sidebar; PR links if `gh` is installed (optional).
**Acceptance:** frame 8 parity (live and archived variants); create 3 projects across 2 repos, switch, archive, resume; tests use temp git repos only.
**Subagents:** `implementer` ×2 (git+projects | project view+todos), `test-engineer`, `ui-polisher`, `reviewer`.

### M5 · Command bar
**Goal:** ⌘K, including safe approve.
**Scope:** `NSPanel` bar (§3.6) with Needs-you, Actions, Recent; fuzzy jump; add todo; new project/session; allowlist storage + matching (§6.3); the inline pane approval bar; full-command preview.
**Acceptance:** frame 3 parity; opens in <50 ms; every shortcut works with a terminal focused; approve works end to end with real Claude Code; non-allowlisted commands never show approve.
**Subagents:** `implementer` ×2 (bar | approval+allowlist), `test-engineer` (XCUITest flows, allowlist edge cases), `ui-polisher`, `reviewer`.

### M6 · Reader
**Goal:** read plans, code and diffs beside the agent.
**Scope:** `WKWebView` reader with vendored markdown-it + highlight.js (offline); file tabs; FSEvents watcher + hook `fileEdited` → auto-open with an "editing" indicator; focus mode (≈50%); outline (⌘⇧O); light/dark.
**Acceptance:** frames 1 and 6 parity; 500-line markdown renders <100 ms; an agent edit appears within 300 ms; no network requests made by the web view.
**Subagents:** `implementer` ×2 (web view+rendering | watcher+auto-open), `test-engineer`, `ui-polisher`, `reviewer`.

### M7 · Polish & hardening
**Goal:** the "polished app" milestone.
**Scope:** everything in §10; empty/error states (daemon down, hooks not installed, worktree conflict, repo moved); crash recovery; window restoration; menus and About; app icon; README; **signing/notarization prepared as documented steps, not executed**.
**Acceptance:** the full release checklist in §10 passes; a 10-minute scripted dogfood scenario runs cleanly (write it in `docs/dogfood.md`).
**Subagents:** `ui-polisher`, `reviewer` (full-app pass), `test-engineer` (soak tests), `implementer` (fixes).

### Post-v1 (separate plans, in this order)
Semantic search (transcript indexing, embeddings, `find:`); Manager; Watchers (LaunchAgent + scheduler + event triggers); Codex and Pi adapters; optional PTY-owning daemon.

---

## 8. Subagent operating model

### 8.1 Roles (definitions in Appendix B → `.claude/agents/`)
| Subagent | Job | Writes to |
|---|---|---|
| `architect` | Contracts first: Swift protocols, IPC message schemas, ADRs. Resolves interface disputes. | `docs/contracts/`, `docs/decisions/` only |
| `implementer` | Builds **one module** on its own branch/worktree. | its module + the contracts it was handed |
| `test-engineer` | Writes tests **from contracts and acceptance criteria, before reading the implementation.** Owns fake-agent, fixtures, snapshot baselines. | `Tests/`, `Tools/fake-agent/`, fixtures |
| `reviewer` | Reviews a diff against this plan: scope creep, concurrency, leaks, force-unwraps, a11y, perf, guardrails. Returns blocking / non-blocking lists. | nothing (read-only) |
| `ui-polisher` | Compares rendered snapshots to `design/` frames; produces concrete spacing/color/type fixes and applies them. | UI code in `Apps/Wheelhouse`, `WheelhouseUI` |

### 8.2 The milestone loop (lead runs this every milestone)
1. **Plan.** Write `docs/milestones/Mx.md`: task list, which subagents, which branches. Keep it under one page.
2. **Contracts.** `architect` produces the protocols and message types the modules share (one pass). Lead skims and approves.
3. **Build in parallel.** Up to **3** `implementer`s in separate git worktrees (`../wheelhouse-wt/mx-<module>`, branches `mx/<module>`), plus `test-engineer` writing tests from the contracts and acceptance criteria at the same time.
4. **Integrate.** Lead merges in dependency order, runs `make build test`, fixes seams.
5. **Review.** `reviewer` on the combined diff. `implementer` fixes blockers. Re-run tests.
6. **Polish (UI milestones).** `make snapshots`; `ui-polisher` views each `artifacts/snapshots/*.png` next to its `design/` frame and fixes differences. Repeat until it matches or the difference is a recorded, deliberate decision.
7. **Close.** Run the acceptance checklist, update `PROGRESS.md`, commit, report to the user (what shipped, what to try, open questions). Stop at gates.

### 8.3 Rules
- **File ownership:** no two subagents edit the same file in a round. `Package.swift`, `project.yml`, `Makefile`, `CLAUDE.md` and this plan are **lead-only**.
- **Hand each subagent only what it needs:** its task, the relevant plan sections, the contracts, and acceptance criteria. Not the whole conversation.
- **Every subagent returns a short report:** what changed, how to verify (exact commands), risks, open questions. Subagents never ask the user directly; the lead batches questions.
- **Tests aren't written by the person who wrote the code.** The `test-engineer` works from the spec; if the implementation fails, that's signal, not a reason to loosen the test.
- **Small steps.** Commit per logical change on the milestone branch with a clear message. Never leave the main branch red.
- **When blocked** (a library misbehaves, an API changed): write findings to `docs/decisions/`, propose two options with a recommendation, and ask at the next gate. Don't thrash.

---

## 9. Testing strategy

| Layer | What | How |
|---|---|---|
| Unit | store, migrations, state machine (priority rules), allowlist matching, adapters | XCTest / Swift Testing; adapters tested against **recorded hook fixtures** (`WheelhouseAgents/Fixtures`) |
| Integration | wheelhouse-hook ⇄ wheelhoused ⇄ store, incl. approval flow, timeouts, daemon-down fallthrough | real sockets, `fake-agent` as the event source |
| Snapshot | every frame (dark + light, 1440×900) and a component sheet | SwiftUI `ImageRenderer` → `artifacts/snapshots/`, compared against baselines and viewed against `design/` |
| UI | ⌘K flows, every shortcut with a terminal focused, split/dock toggles | XCUITest |
| Real-agent | one smoke test per milestone against real Claude Code | opt-in: `make test-real` (costs tokens) |
| Soak | 10 panes for 30 min with scripted traffic: leaks, CPU, memory | `make soak` |

Rules: default tests never call a real agent or the network; git tests use temp repos; DB tests use throwaway files. Targets: WheelhouseCore ≥ 80% line coverage; **100%** of adapter event mappings and allowlist cases covered.

---

## 10. Polish and release bar (milestone M7 checklist)

**Performance (targets: measure, then adjust with the user):** cold launch to interactive <1.0 s · ⌘K opens <50 ms · palette typing at 60 fps · sidebar updates ≤100 ms after a hook event · 10 idle panes <5% CPU · no memory growth over the soak run.

**Interaction:** every action reachable by keyboard · visible focus rings · tooltips on icon-only buttons (shortcut hints live there, not in the title bar) · no layout shift when selecting rows · transitions ≤150 ms and Reduce Motion respected · smooth divider drags · pane sizes, sidebar state and open panels persist · dark/light follow the system · hover/pressed states on everything clickable.

**Accessibility:** VoiceOver labels for every glyph and icon button · text contrast ≥4.5:1 (check 11px muted text in both themes) · state is never color-only · full keyboard navigation of the command bar.

**Robustness:** wheelhoused crash → app reconnects · app crash → sessions listed and resumable · hooks not installed → clear inline banner with the fix · todos never lost (WAL) · worktree/repo missing → recoverable error state · wheelhouse-hook failure never blocks or auto-approves an agent.

**Security/privacy:** socket `0600` in the app-support dir · exact-match allowlist · no network calls from the app or the reader · logs never include command output or file contents.

**Release:** app icon, About, menus, README with install steps, `docs/release.md` describing signing + notarization **as steps for the user to run**. Do not run them.

---

## 11. Guardrails — ask the user first

- **Never write to `~/.claude/` or any global agent config.** Show snippets; the user applies them.
- **Never** sign, notarize, publish, upload, tag a release, or push to any remote. **Never** use `sudo`.
- **Never** add a dependency outside the approved list (§4.1).
- **SQL:** schema and migration SQL is surfaced in the PR/summary for the user's review before it is first applied. Agents run SQL only against Wheelhouse's own test databases.
- **No destructive git** on the user's real repos. Tests use temp repos; the app's worktree/branch deletion needs an explicit user action in the UI.
- Real-agent tests and anything that spends tokens run only on request.
- Don't build post-v1 features early; don't redesign the UI; don't restyle the agent TUI.

---

## 12. Risks

| Risk | Mitigation |
|---|---|
| libghostty API changes (no tagged version) | pin a commit; wrap behind `WheelhouseTerminal`; upgrade deliberately |
| Terminal swallows app shortcuts | key-routing layer + a test per shortcut with terminal focused |
| Hook blocks too long / timeout unknown | measure in the Spike; default 30 s then fall through; never block on daemon failure |
| Hook schema drift across Claude Code versions | adapter fixtures; a `Verify` button; fail soft (unknown event → ignore) |
| Per-hook process overhead slows the agent | subscribe only to the six events in §6.2; `wheelhouse-hook` <15 ms, fire-and-forget |
| Two writers on SQLite | WAL + busy timeout; wheelhoused single-writer for state tables |
| Worktree edge cases (dirty tree, branch exists, repo moved) | explicit error states; tests with temp repos |
| Scope creep from parallel subagents | file ownership rules, lead-only shared files, reviewer scope check |

---

## 13. Open decisions (defaults in bold; the user confirms at the first gate)

1. Minimum macOS: **14**.
2. App name: **Wheelhouse** (working name; keep it in one constant).
3. Accent color: **as in §3.8.**
4. Approval timeout before falling back to the native prompt: **30 s**, adjust after the Spike.
5. Fork Forge or build from scratch: **build from scratch, use Forge as reference only.**
6. Allowlist seed rules: **empty**; the user adds exact commands from the approval bar ("Always allow this exact command").

---

## Appendix A — `CLAUDE.md` (copy to the repo root)

```markdown
# Wheelhouse
Native macOS (SwiftUI) agent-session orchestrator. Full spec: WHEELHOUSE_PLAN.md — read it first.

## Commands
make bootstrap | build | test | snapshots | lint | ghosttykit | test-real | soak

## Conventions
- Swift 6 toolchain, macOS 14+, SwiftUI + Observation. AppKit only where WHEELHOUSE_PLAN.md §4.1 allows.
- No force-unwraps or `try!` outside tests. No hard-coded colors or fonts: use WheelhouseUI tokens.
- Modules talk through protocols in docs/contracts/. Never import GhosttyKit outside WheelhouseTerminal.
- Files under ~300 lines; views small and composable; no business logic in views.
- Every state/shortcut/glyph has a test. UI work ends with `make snapshots` and a comparison to design/.
- Commit small, message = what + why. Never leave main red.

## Guardrails
See WHEELHOUSE_PLAN.md §11. Never touch ~/.claude, sign/publish/push, or add dependencies without asking.

## Workflow
Lead orchestrates subagents per WHEELHOUSE_PLAN.md §8. Update PROGRESS.md at the end of every milestone.
```

## Appendix B — Subagent definitions (`.claude/agents/*.md`)

*(Check the current Claude Code subagent file format before saving; adjust frontmatter if it differs.)*

`architect.md`
```markdown
---
name: architect
description: Defines module contracts (Swift protocols, IPC schemas) and ADRs for Wheelhouse before implementation starts. Use at the start of each milestone.
tools: Read, Grep, Glob, Write
---
You design interfaces, not features. Read WHEELHOUSE_PLAN.md and the milestone file. Produce minimal Swift protocol sketches and Codable message schemas in docs/contracts/, plus short ADRs in docs/decisions/ for any non-obvious choice. Prefer the smallest interface that satisfies the acceptance criteria. Never edit feature code. Return: contracts written, decisions made, open questions.
```

`implementer.md`
```markdown
---
name: implementer
description: Implements ONE Wheelhouse module on its own branch/worktree from given contracts and acceptance criteria.
tools: Read, Grep, Glob, Edit, Write, Bash
---
You build exactly the module you are assigned, in your worktree, touching only your module's files and the contracts provided. Follow CLAUDE.md. Do not edit Package.swift, project.yml, Makefile or the plan; ask the lead. Keep `make build` green. Do not write the acceptance tests (the test-engineer does); write only small unit tests for your own internals. Return: what changed, exact verify commands, risks, open questions.
```

`test-engineer.md`
```markdown
---
name: test-engineer
description: Writes tests from contracts and acceptance criteria, independent of the implementation. Owns fake-agent, fixtures and snapshot baselines.
tools: Read, Grep, Glob, Edit, Write, Bash
---
Derive tests from WHEELHOUSE_PLAN.md, docs/contracts/ and the milestone acceptance criteria BEFORE reading implementation code. Cover edge cases (timeouts, daemon down, unknown events, exact-match allowlist). Never loosen a test to make it pass: report the failure instead. Default tests never use a real agent or the network. Return: tests added, coverage gaps, failures found.
```

`reviewer.md`
```markdown
---
name: reviewer
description: Read-only review of a Wheelhouse diff against the plan, guardrails, concurrency safety, accessibility and performance.
tools: Read, Grep, Glob, Bash
---
Review the diff against WHEELHOUSE_PLAN.md. Check: scope creep, guardrail violations (§11), retain cycles, main-thread blocking, data races, force-unwraps, hard-coded colors, missing accessibility labels, shortcut routing with a focused terminal, hook/daemon failure paths (must fail open to the native prompt, never auto-approve). Return two lists: BLOCKING and NON-BLOCKING, each with file:line and a concrete fix. Do not edit files.
```

`ui-polisher.md`
```markdown
---
name: ui-polisher
description: Compares rendered Wheelhouse snapshots to design frames and fixes spacing, color, type and motion differences.
tools: Read, Grep, Glob, Edit, Write, Bash
---
Run `make snapshots`. For each artifacts/snapshots/*.png, view it next to the matching design/ frame. List concrete differences (px spacing, token, font size, alignment, missing element), fix them in UI code using WheelhouseUI tokens only, re-render, repeat. Record deliberate deviations in docs/decisions/. Also check dark and light, hover/focus states, and that selection never changes row height.
```

## Appendix C — `fake-agent` spec (`Tools/fake-agent/`)

A small executable that stands in for a real agent so tests are fast, free and deterministic.
- Reads a script (JSON lines): `{ "after_ms": 200, "emit": "UserPromptSubmit" }`, `{ "emit": "PermissionRequest", "tool": "Bash", "command": "./gradlew test" }`, `{ "print": "…ANSI text…" }`, `{ "emit": "Stop" }`, `{ "exit": 1 }`.
- Emits hook events exactly like the real agent by invoking `wheelhouse-hook` with realistic JSON on stdin (shapes copied from recorded real events).
- Honors the approval contract: if `wheelhouse-hook` prints allow JSON, continue; if it prints nothing, print a fake native prompt and wait for stdin.
- Prints scripted terminal output so layout and scrollback can be tested.
- Ships scripts: `happy-path`, `permission-allowlisted`, `permission-fallthrough`, `error-exit`, `many-events`.

## Appendix D — Makefile targets
```
bootstrap   brew/xcodegen/zig checks, submodule init, xcodegen generate
ghosttykit  build GhosttyKit.xcframework from vendor/ghostty (cached by commit SHA)
build       xcodebuild -scheme Wheelhouse build (+ wheelhoused, wheelhouse-hook)
test        unit + integration + snapshot comparison (fake-agent only)
snapshots   render all frames to artifacts/snapshots/
lint        swift-format / swiftlint as configured
test-real   opt-in smoke test against real Claude Code (spends tokens)
soak        10-pane 30-minute soak
```
