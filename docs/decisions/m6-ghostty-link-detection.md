# M6: Ghostty built-in link detection (contract 2.3)

Verdict: **UNVERIFIED on real agent output; sufficient on synthetic output except hard-wrapped paths, bare file names and paths with spaces.**
Do not call it "sufficient" until the live replay below is done on the user's machine.

## What was tested (headless, real Ghostty surface, repeatable)
`Packages/WheelhouseTerminal/Tests/WheelhouseTerminalTests/LinkDetectionRealSurfaceTests.swift` creates a real `TerminalSurfaceView`, has the child `cat` a fixture, then synthesises a cmd-held pointer move (`ghostty_surface_mouse_pos` with `GHOSTTY_MODS_SUPER`) and a cmd-click (press + release) on each case, and records what `GHOSTTY_ACTION_MOUSE_OVER_LINK` / `GHOSTTY_ACTION_OPEN_URL` delivered through `onHoverLink` / `onOpenLink` (the real `action_cb` path). Run: `swift test --filter LinkDetection` in `Packages/WheelhouseTerminal` (about 40 s; prints one `LINKDETECT` row per case).
Surfaces: 125 columns (case lines) and 41 columns (soft wrap). Every case below was hovered and clicked; hover and open agreed in every row.

| Case (text around it) | Ghostty `raw` | Verdict |
|---|---|---|
| absolute `/Users/x/proj/src/Foo.swift` | same | detected |
| `src/Foo.swift` | same | detected |
| `./src/Foo.swift` | same | detected |
| `../docs/PLAN.md` | same | detected |
| `~/work/notes.md` | `~/work/notes.md` (not expanded; resolver expands) | detected |
| `src/Foo.swift:42`, `:42:7` | whole string incl. `:42:7` | detected (resolver strips the suffix) |
| in `( )`, backticks, `" "`, `[t](path)` | path only | detected |
| trailing `,` or `:` | path only | detected |
| trailing `.` (`src/Foo.swift.`) | `src/Foo.swift.` | partial (period swallowed; resolver rule 3.2.1 strips it) |
| inside a box `│ src/Foo.swift   │`, absolute too | path only | detected |
| diff header `a/src/Foo.swift`, `+++ b/src/Foo.swift` | `a/src/Foo.swift`, `b/src/Foo.swift` | detected (resolver rule 3.2.3 handles the prefix) |
| `https://example.com/a?b=c` | same | detected |
| OSC 8 hyperlink (target `/Users/x/proj/osc.md`, text "the doc") | the OSC 8 URI | detected |
| path with spaces `/Users/x/my proj/Foo.swift ok` | `/Users/x/my proj/Foo.swift ok` | partial: over-captures the next word, resolver finds nothing, silent no-op (expected miss, recorded only) |
| bare name `PLAN.md` | none | **missed** (the default regex needs a `/` in a relative path) |
| soft wrap at the pane edge (41 columns), hover on head or on tail | whole path, both rows | detected |
| hard wrap (real `\n` inside the path) | `/Users/x/proj/very/long/dir/` on the first row, `nested/Foo.swift` on the second: two separate links | **missed** (neither half is the file; the first is a directory, so both become silent no-ops) |

Source facts (vendored Ghostty, `src/config/url.zig`, `Surface.zig`): the default matcher covers schemes, `/`, `./`, `../`, `~/`, `$VAR/`, `.hidden/` and bare relative paths that contain a `/` and a dot. Text matches are reported with kind `unknown` (not `text`); OSC 8 with `osc8`; contract kind `text` is therefore rare, the resolver must not depend on the kind. A relative match is rewritten to an absolute path only when the terminal has an OSC 7 pwd and the file exists, otherwise the raw string is delivered, so `LinkResolver` resolves against the session cwd.

## Config knobs found
`link-url` (bool, default true, the matcher above), `link-osc8` (bool, default true), `link-previews`. `link = ...` (custom regex) exists in the config struct but is commented **"TODO: This can't currently be set!"** in the pinned Ghostty: contingency 2.4.1 (config regex) is NOT available. The only contingency left is 2.4.2 (rejoin via `ghostty_surface_read_text` plus the `FileProbing` existence guard). Not built (user approval required).

## NOT tested
- Live Claude Code and Codex output: needs the user's machine (Claude's and Codex's own renderers decide where they hard-wrap, how they box and what they bold or underline). No capture exists in `Tests/Fixtures/terminal-links/` yet. Step 4 of 2.3 is open: replay one captured Claude session and one Codex session through this same harness (`run(_:width:)` takes plain text, so recorded bytes can be fed with minimal change).
- Bold/underline/colour SGR around paths, Claude TUI redraws and alternate-screen behaviour (the fixture is plain text).
- A real pointer through AppKit tracking areas (the harness calls the Ghostty C API with the same arguments `TerminalSurfaceView.pos/button` pass).
- The `WHEELHOUSE_LINK_VERIFY` env gating of 2.3 is not used: the synthetic suite runs in `make test`.

## Recommendation
Ship on the built-in detection. Expect the common case (an absolute or `dir/file` path on one row, with or without `:line:col`) to work. Hard-wrapped paths in agent boxes are the likely real-world gap: if the live replay shows it matters, approve contingency 2.4.2. Debug logging: `WHEELHOUSE_LINK_LOG=<file>` (DEBUG builds only) appends `{"t","kind","sha","len"}` per hover/open; it records a SHA-256 prefix and the length, never the text (deviation from 2.3 step 1, which allowed the raw string; the test output above is the exact-text evidence).
