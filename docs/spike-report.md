# M1 Spike report

**Recommendation: proceed (with the caveats at the bottom).** All three risky bets work. Visual terminal checks still need a human eye.

## (a) GhosttyKit builds from a pinned commit — PASS
- Pin: `vendor/GHOSTTY_PIN` (`11ed660d…`, submodule `vendor/ghostty`). Needs zig 0.17.1 (matches `minimum_zig_version`) and Apple's Metal Toolchain (`xcodebuild -downloadComponent MetalToolchain`, ~840 MB, one-time).
- `make ghosttykit` → `vendor/ghostty/macos/GhosttyKit.xcframework` (arm64 only, `-Dxcframework-target=native`) and writes a `module.modulemap` so SwiftPM can import it.
- `WheelhouseTerminal` is the only module importing GhosttyKit; it compiles in Swift 5 language mode (C-callback heavy). Surface/key/mouse/clipboard code follows the reference macOS app in `vendor/ghostty/macos/Sources/Ghostty`.

## (b) Terminal in a SwiftUI window — PASS on what could be automated
- Typed text reaches the pty (verified: `cat > file` pane received the keystrokes + Enter).
- ⌘K / ⌘J / ⌘B (menu key equivalents) are intercepted at app level **while a terminal pane has focus** (verified through a logged side channel; each fired once per press). Mechanism: `TerminalSurfaceView.performKeyEquivalent` offers ⌘-events to the main menu first.
- 6 panes (3×2 grid) of real `claude` TUIs run at once.
- **Not verified by me (no screen-capture permission in this environment) — please eyeball:** colors, scrollback, mouse selection, resize reflow, paste with ⌘V, ctrl-C/arrow keys. **Known gaps:** no `NSTextInputClient`, so IME/dead keys/accents won't compose; no ghostty action callbacks (title, bell, etc.).
- Side effect: ghostty loads the user's default config files (`~/.config/ghostty`), so Wheelhouse terminals inherit Ghostty settings. Decide in M2 whether to isolate.

## (c) Hook → wheelhoused → UI state — PASS
Real Claude Code 2.1.330 driven with `claude -p --settings <file>` (hooks in a settings file we pass, nothing written to `~/.claude`): `idle → working → done → idle` observed for the session; the window shows the state via a subscribed IPC client. `WHEELHOUSE_SESSION_ID` correlation works; sessions without it are ignored.

## (d) Approval relay — PASS with real Claude Code
Sequence seen: `working → waiting "Bash: mkdir …" → pending → resolved allow → working → done`. The command ran only after `wheelhoused --approve`. Tests (16, real sockets) also cover non-allowlisted fallthrough, timeout fallthrough, wheelhoused-down fallthrough (hook prints nothing, exit 0), garbage input never approving, and exact-match allowlist edge cases (`./gradlew other`, `&& curl evil`, trailing space).
Gotchas found:
- The user's own global permission rules auto-allow many commands, so no PermissionRequest fires for them; the test needed `--setting-sources project`. In the real app Wheelhouse's approve only shows for requests Claude Code would actually have prompted for.
- `echo` and `touch` inside the cwd never prompt in default mode; only e.g. `mkdir` outside cwd did.
- Notification(permission_prompt) arrives ~6 s after the prompt per the docs; PermissionRequest is the immediate signal, so state = waiting comes from PermissionRequest.

## (e) Measurements
| Metric | Result | Target |
|---|---|---|
| `wheelhouse-hook` startup (swiftc -O, connect-fail path) | ~5.0 ms (floor for fork/exec: 2.3 ms) | <15 ms ✅ |
| `wheelhouse-hook` as built by Xcode Release | ~8.5 ms | <15 ms ✅ |
| hook spawn → subscriber receipt | p50 1.7 ms, p95 2.6 ms, max 7.1 ms | ≤100 ms ✅ |
| Blocked hook lifetime | held 30.3 s, then printed nothing, exit 0 | — |
| Claude Code max hook blocking time | docs: default command-hook timeout 600 s (30 s on UserPromptSubmit); no other cap found | 30 s default OK; settings `timeout` must be ≥ 30 |
| Idle CPU, 6 `claude` panes | Wheelhouse.app 0.2–1.3 % (child `claude` processes not included) | <5 % ✅ |
| Memory, 6 panes | 130 MB RSS (Wheelhouse.app) | — |

## Docs facts (current Claude Code)
Event names and stdin fields as used in `ClaudeCodeAdapter` fixtures. Allow output: `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}`; empty stdout + exit 0 = native prompt. Resume: `claude --resume <session-id>`; transcripts `~/.claude/projects/<cwd-with-non-alphanumerics→->/<session-id>.jsonl`. Deny shape (`behavior: "deny"`, `message`) inferred from field docs, not an example — we never use it (deny falls through).

## Risks / open items
1. Visual terminal parity and IME need a manual pass (above).
2. arm64-only xcframework; universal needs `-Dxcframework-target=universal`.
3. Deny currently falls through to the native prompt. Do we want a real deny? (default: no)
4. `SessionEnd` error detection is a guess (`reason == "error"`); real exit code must come from the PTY owner (the app).
5. wheelhoused spawns one thread per connection and takes ~1 s to listen after launch — fine now; add retry in the app (already done in the spike) and revisit for volume.
6. A hook whose process dies mid-approval leaves the pending approval visible until the daemon timeout.
7. Metal Toolchain + zig are build prerequisites; `make bootstrap` only warns about zig today.
