# M6 test notes (test-engineer)

Tests were written from docs/contracts/m6.md; where it was ambiguous the stricter reading is tested and listed here.

## Ambiguities (stricter reading tested)
1. `LinkResolver`: `docs/ipc.md#wire` (non-`#L` fragment on a file link) opens the file, fragment dropped.
2. `LinkResolver`: `C:\x` is a relative path -> `ignored(.notFound)` (not `.unsupportedScheme`). `file://otherhost/...` must not open.
3. `BridgeCodec.decodeWeb`: href > 4096 bytes is dropped at the codec. Contract says only "Swift drops it". The host-level test (BridgeHostTests) passes either way; the codec-level one is the strict reading.
4. `ReaderModel.setMode` refuses modes outside `availableModes` (contract only disables the UI toggle).
5. `FileLoading`/kind at open: tests use paths with extensions and `FakeLoader`; how the model reads size/head is not specified.
6. Settle timer (1.5 s): tests advance the fake clock then poll up to 5 s real time, so clock-driven and timer-driven models both pass.
7. `HTMLScan`: inline `onclick`/`onload` sets `needsScript`; `<a href>` is not an external ref.
8. Exact-match allowlist: `wheelhouse-reader://app/reader.js/` (trailing slash) must 404. Contract says whitelist of names; vendor/* is not tested beyond the two libraries.
9. `KeyRouting.behaviour` has no state; tests use `ReaderKeyState` (shell API, not in the contract) for the 7.5 enabling rules, and `toggleReaderFull()`/`escapeReader()`/`readerOutlineOpen` as the shell's entry points.
10. Dock shell link cwd: assumed to be the project worktree.
11. `hasChanges` for a file outside the worktree is `.none`; `diff` of an unchanged tracked file is `status == .unchanged`.

## Gaps (not written)
- `GhosttyLinkDetectionTests` (2.3): needs a synthesised cmd-held mouse path in WheelhouseTerminal. Fixture script exists: `Tools/fake-agent/scripts/link-fixture.jsonl`. Real-output captures in `Tests/Fixtures/terminal-links/` are manual.
- `GitDiffProvider` 5 s timeout test: no injection point for the git runner or timeout.
- Web `LiveReloadTests` (file write -> `rendered` p95 < 300 ms): only the FSEvents -> FileChange half is tested (WheelhouseReaderTests/LiveReloadTests).
- `testCmdClickPathOpensReaderAndEscReturns` and the other `make test-ui` cases (Tests/UI).
- `ReaderViewsTests` (header/tab/notice view states) and ReaderOutline keyboard behaviour: no view-model API to test against. Only the badge spec, glyphs and structural checks are covered.
- `reader-outline-dark`, `reader-html-notice-dark` chrome (notice bar) snapshots; the page part exists (`reader-html-notice-dark-page`).
- Code `:line` highlight (brief) is not asserted, only the scroll.

## Package.swift (lead)
`Packages/WheelhouseReader/Tests/WheelhouseReaderWebTests` needs a target:
`.testTarget(name: "WheelhouseReaderWebTests", dependencies: ["WheelhouseReader", "WheelhouseCore", "WheelhouseUI"])`.
It was built and run from a scratch copy with exactly that target. Snapshots need `WHEELHOUSE_SNAPSHOT_DIR` or the real repo path.
