# Development guide

## First-time setup

```sh
git clone --recurse-submodules https://github.com/sanchitkalra/wheelhouse-app
cd wheelhouse-app
brew install xcodegen zig            # zig 0.17.x
xcodebuild -downloadComponent MetalToolchain   # one time, ~840 MB
make ghosttykit                      # slow; builds GhosttyKit.xcframework from the pinned commit
make bootstrap build
```

If you cloned without `--recurse-submodules`, `make bootstrap` runs `git submodule update --init` for you.

## Commands

| Command | What it does |
|---|---|
| `make bootstrap` | Checks tools, updates the submodule, runs `xcodegen generate` |
| `make build` | Debug build to `.build/xcode` |
| `make test` | `swift test` in each package, 10-minute timeout per package |
| `make test-ui` | XCUITest suite (`WheelhouseUITests`); needs a logged-in GUI session and Accessibility permission for the runner. Has not been run end to end yet |
| `make snapshots` | Renders UI frames to `artifacts/snapshots/` (git-ignored) to compare with `design/` |
| `make ghosttykit` | Rebuilds the Ghostty xcframework |
| `make lint`, `test-real`, `soak` | Placeholders, not implemented |

Release build:

```sh
xcodebuild -project Wheelhouse.xcodeproj -scheme Wheelhouse -destination 'platform=macOS' \
  -configuration Release -derivedDataPath .build/xcode-rel build
```

## Running a Debug build

```sh
open -n .build/xcode/Build/Products/Debug/Wheelhouse.app \
  --env WHEELHOUSE_CLAUDE_EXTRA_ARGS="--settings /tmp/wheelhouse-e2e/settings.json"
```

- Debug runs use their own database, `wheelhouse-debug.sqlite`, so they never touch your real data. The Debug menu has **Load sample data** and **Remove sample data** (sample ids only).
- `WHEELHOUSE_CLAUDE_EXTRA_ARGS` lets you pass `--settings <file>` so a dev run gets hooks without touching `~/.claude`.
- Do not inject keystrokes into the frontmost app without checking that it is the Debug instance.

## Environment variables

| Variable | Used by | Meaning |
|---|---|---|
| `WHEELHOUSE_SESSION_ID` | agent, `wheelhouse-hook` | Set by the app on each session; hooks without it exit silently |
| `WHEELHOUSE_SOCKET` | all three processes | Override the socket path (default `~/Library/Application Support/Wheelhouse/wheelhoused.sock`) |
| `WHEELHOUSE_DB` | `wheelhoused` | SQLite path shared with the app; unset means memory-only |
| `WHEELHOUSE_LOG` | `wheelhoused` | JSONL log of events, state changes and approvals |
| `WHEELHOUSE_APPROVAL_TIMEOUT` | hook, daemon | Seconds the hook waits for an approval (default 30, clamped 0.1 to 35) |
| `WHEELHOUSE_CLAUDE_EXTRA_ARGS` | app | Extra args for launched Claude sessions (dev) |
| `WHEELHOUSE_SNAPSHOT_DIR` | snapshot tests | Where snapshots are written |
| `WHEELHOUSE_UITEST_SEED` | app (Debug) | Seeds a deterministic dataset for UI tests |

## Hooks

Install the hook snippet shown in the app's hooks sheet into `~/.claude/settings.json` yourself (merge, don't overwrite, and keep a backup). For quick experiments, use the `--settings` route above instead. Wheelhouse subscribes only to `SessionStart`, `UserPromptSubmit`, `PermissionRequest`, `Notification`, `Stop` and `SessionEnd`. Set the permission hook's `timeout` to at least 30 seconds.

## Debugging tips

- `wheelhoused --watch` prints live state changes; `wheelhoused --approve <id>` approves a pending request from a shell.
- `Tools/fake-agent` plays scripted hook sequences (`Tools/fake-agent/scripts/*.jsonl`) so you can exercise states and approvals without spending tokens.
- A helper that dies instantly at launch is usually a stale signature: rebuild so the post-build phase re-copies and re-signs it.
- A session stuck "working" after quitting an agent: check that `SessionEnd` reaches the hook and that the daemon is running.
- If a test run hangs, the per-package timeout in `make test` will fail it instead of blocking.

## Conventions (short version)

Swift 6 toolchain, macOS 14+. No force-unwraps or `try!` outside tests. No hard-coded colors or fonts: use WheelhouseUI tokens. Modules talk through protocols and the docs in `docs/contracts/`. Never import GhosttyKit outside `WheelhouseTerminal`. Files under about 300 lines; views small, no business logic in views. Every state, shortcut and glyph has a test. UI work ends with `make snapshots` and a comparison to `design/`. Commit small: message is what plus why; never leave `main` red. The full list is in [`CLAUDE.md`](../CLAUDE.md).

## Migrating an old Helm install

The project was renamed from Helm to Wheelhouse. A machine that ran the old build still has:

- the app at `/Applications/Helm.app`
- data in `~/Library/Application Support/Helm/` (`helm.sqlite`, `helmd.sock`)
- global Claude hooks that call the old `helm-hook` binary

To move to the new build:

1. Quit Helm. **Quitting closes running Claude tabs**; they return as "Not running — Resume".
2. `mv ~/Library/Application\ Support/Helm ~/Library/Application\ Support/Wheelhouse`, then rename `helm.sqlite` (and any `-wal`/`-shm` files) inside it to `wheelhouse.sqlite`.
3. Install the new `Wheelhouse.app`, open it, and replace the old hook entries in `~/.claude/settings.json` with the snippet from the hooks sheet (it points at `wheelhouse-hook`).
4. Remove `/Applications/Helm.app` once you are satisfied.

Bundle identifier changed from `dev.helm.Helm` to `dev.wheelhouse.Wheelhouse`, so macOS treats it as a different app (permissions are asked again).

## Releasing

See [`release.md`](release.md). `make release` builds the Release app and creates a draft GitHub Release; publishing is a manual step.
