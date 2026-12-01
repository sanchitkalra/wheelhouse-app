# How it's built

## Toolchain

| Piece | Choice | Why |
|---|---|---|
| Language / UI | Swift 6 toolchain, SwiftUI, Observation (`@Observable`), structured concurrency; macOS 14+ | Native, modern, no UIKit baggage. AppKit only where needed: command-bar `NSPanel`, key routing, hosting the Ghostty `NSView`, `WKWebView`. |
| Terminal | libghostty via `GhosttyKit.xcframework`, built with Zig from a **pinned commit** (`vendor/ghostty`, `vendor/GHOSTTY_PIN`) | Real terminal quality and Metal rendering. The API is unversioned, so the pin and a wrapper module (`WheelhouseTerminal`) contain the blast radius of upgrades. |
| Storage | SQLite through GRDB 7.9.0 (exact pin), WAL mode | Local, transactional, inspectable. |
| Project generation | XcodeGen (`project.yml`) | The Xcode project is text; `Wheelhouse.xcodeproj` is generated and git-ignored. |
| Modules | Local Swift packages under `Packages/` | Enforces the dependency rules at compile time. |
| Reader JS | Vendored markdown-it and highlight.js, versions and hashes in `vendor.lock` | No CDN, no network at runtime. |
| Tests | Swift Testing / XCTest, SwiftUI `ImageRenderer` snapshots, XCUITest, a scripted `fake-agent` | See below. |

Approved dependencies are only: GRDB, XcodeGen (tooling), Zig (to build Ghostty), and the two vendored JS libraries. Adding anything else requires asking first.

## Build pipeline

`make ghosttykit` runs `zig build -Doptimize=ReleaseFast -Demit-xcframework=true -Dxcframework-target=native` inside `vendor/ghostty` and writes a `module.modulemap` so SwiftPM can import it (arm64 only today; needs the Metal Toolchain). `make bootstrap` runs XcodeGen. `make build` runs `xcodebuild` into `.build/xcode`.

The app target has a post-build phase that copies the helpers (`wheelhoused`, `wheelhouse-hook`, `fake-agent`) into `Contents/Helpers/`. It `rm`s each helper before copying and then ad-hoc re-signs it: overwriting a signed binary in place leaves a stale cached signature and the kernel kills the helper at launch. (This is ad hoc signing for local use, not release signing; see [`decisions/m3-helper-signing.md`](decisions/m3-helper-signing.md).)

## The multi-agent build process

Wheelhouse was built *by* coding agents, orchestrated by one **lead** agent following [`WHEELHOUSE_PLAN.md`](../WHEELHOUSE_PLAN.md) §8. The same process is documented here because it explains the shape of `docs/` and why tests look the way they do.

**Subagents** (definitions in [`.claude/agents/`](../.claude/agents)):

| Agent | Job | Writes to |
|---|---|---|
| `architect` | Contracts first: Swift protocols, IPC schemas, ADRs | `docs/contracts/`, `docs/decisions/` only |
| `implementer` | Builds **one module** from the contract | its module |
| `test-engineer` | Writes tests **from contracts and acceptance criteria**, independent of the implementation | `Tests/`, `Tools/fake-agent/`, fixtures |
| `reviewer` | Read-only review of a diff against the plan, guardrails, concurrency, a11y, performance | nothing |
| `ui-polisher` | Compares rendered snapshots to `design/` frames and fixes spacing, color, type, motion | UI code |

**The milestone loop** (every milestone):

1. **Plan**: `docs/milestones/Mx.md`, one page.
2. **Contracts**: the architect writes `docs/contracts/mx.md`; the lead approves and answers open questions.
3. **Seam commit**: compiling stubs and fakes for every public type, so parallel work can start.
4. **Build in parallel**: up to three implementers on disjoint files, plus a test-engineer working from the contract.
5. **Integrate**: the lead merges in dependency order and runs `make build test`.
6. **Review**: the reviewer returns blocking and non-blocking lists; blockers are fixed.
7. **Polish** (UI milestones): `make snapshots`, then the ui-polisher compares each snapshot to its design frame; deviations are recorded in `docs/decisions/`.
8. **Close**: acceptance checklist, update `PROGRESS.md`, report to the user. The user reviews by hand in the running app, and fix rounds are named (M4b, M4c).

**Rules that make it work:**

- **Disjoint file ownership.** No two agents edit the same file in a round. `Package.swift`, `project.yml`, `Makefile`, `CLAUDE.md`, `PROGRESS.md` and the plan are lead-only.
- **Tests are not written by the author of the code.** The test-engineer works from the contract; a failing implementation is a signal, not a reason to loosen the test.
- **Subagents never run git;** the lead commits (small commits, "what + why", never leave `main` red).
- **Subagents never ask the user;** the lead batches questions at gates.
- **Hand each agent only what it needs:** its task, relevant plan sections, the contracts, acceptance criteria.

**Guardrails** (plan §11): never write `~/.claude`, never sign/notarize/publish/push, never use `sudo`, never add dependencies without asking, surface schema SQL for review before first applying it, no destructive git on real repos (tests use temp repos), real-agent tests only on request.

## Testing strategy

| Layer | What | How |
|---|---|---|
| Unit | Store, migrations, state machine priorities, allowlist matching, adapters | Swift Testing; adapters run against **recorded hook fixtures** |
| Integration | `wheelhouse-hook` ⇄ `wheelhoused` ⇄ store including approvals, timeouts and daemon-down fallthrough | Real sockets; `fake-agent` as the event source |
| Snapshot | Every frame in dark and light, plus a component sheet | `ImageRenderer` to `artifacts/snapshots/`, compared to `design/` |
| UI | Command bar flows, every shortcut with a terminal focused | XCUITest (needs a GUI session and Accessibility permission) |
| Real agent | A smoke test per milestone against real Claude Code | Opt-in, costs tokens |
| Soak | Many panes for a long run: leaks, CPU, memory | Planned |

Defaults: tests never call a real agent or the network; git tests use temp repos; DB tests use throwaway files. Conventions: **every state, shortcut and glyph has a test**; WheelhouseCore targets at least 80% coverage and 100% of adapter event mappings and allowlist cases. Examples of what the suites assert: exact-match allowlist edge cases (`./gradlew other`, `&& curl evil`, trailing space), daemon-down fallthrough, hidden-Unicode rejection, and that app shortcuts reach the menu while a real terminal surface has focus.

`make test` runs each package with a 10-minute timeout, because a hung run once blocked for hours.

## History by milestone

| Milestone | What shipped |
|---|---|
| **M-S Setup** | Repo layout, `project.yml`, empty packages, Makefile, `CLAUDE.md`, subagents, fake-agent stub, design frames |
| **M1 Spike** | Proved GhosttyKit builds from a pinned commit, a real terminal in SwiftUI with app-level shortcuts winning, hook to daemon to UI state, and the approval relay with real Claude Code. Report: [`spike-report.md`](spike-report.md) |
| **M2 Foundation** | Core models, GRDB store and schema v1, tokens and components, the three-pane shell, rail, status bar, persisted layout, snapshot helper |
| **M3 Live sessions** | Sessions in Ghostty, tabs, splits, dock, resume, `wheelhoused` and `wheelhouse-hook`, live state in the sidebar, hooks sheet, focus-following shortcuts |
| **M4 / M4b / M4c** | Projects and git worktrees, project view, new-project flow, todos, archive, agent picker, destructive-action confirmations, empty-session cleanup |
| **M5 Command bar and approvals** | ⌘K, the approvals backend and inline approval bar, rules sheet, the single `AppShortcut` registry |
| **M6 Reader** | Reader pane, terminal link opening, diffs, images, HTML preview, live reload, full-window mode. A usable build; review, snapshot comparison and some fixes are pending |

Per-milestone detail: [`milestones/`](milestones), [`contracts/`](contracts) and [`decisions/`](decisions). The running log and backlog is [`PROGRESS.md`](../PROGRESS.md).

## What the process taught us (gotchas worth remembering)

- Overwriting a signed helper binary in place gets it killed at launch: delete, copy, re-sign.
- Launching the app from inside a Claude session leaks `CLAUDE_*` environment variables into children; the app strips them at startup.
- A user's own global permission rules auto-allow many commands, so no `PermissionRequest` fires for them. Wheelhouse's approve bar only appears for requests Claude Code would actually have prompted for.
- `ImageRenderer` cannot draw `TextField` or `ScrollView`; snapshot variants switch to a static layout.
- SwiftUI sheets and menu key equivalents cannot be driven from the test harness, so those behaviors rely on the XCUITest suite and manual checks.
- A child `claude` process inside a tab can report state into that tab; the session id is bound to the first id only (a known remaining edge).
- Disabled menu items still swallow their key; that is a feature, not a bug, and the key-routing design depends on it.
