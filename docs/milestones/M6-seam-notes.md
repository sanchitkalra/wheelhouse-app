# M6 seam notes

Compiling stubs of the m6 contract. All paths under `Packages/`. "stub" = neutral, never crashes; `TODO(owner X)` marks the body to replace.
Real already (trivial): `FileGrants`, `FakeFileProbe`, `FakeLoader`, `FakeFileWatcher`, `FakeURLOpener`, `FakeDiffProvider`, `FakeReaderBridge`, Bridge Codable + `BridgeCodec`, `ReaderLog.pathHash`, `ReaderGlyph`, syntax/diff tokens.

## WheelhouseCore/Git (A)
`DiffProvider.swift`: DiffLine, DiffHunk, FileDiff, DiffError, DiffAvailability, DiffProviding, FakeDiffProvider. `UnifiedDiff.swift`: UnifiedDiff.parse (stub). `GitDiffProvider.swift`: GitDiffProvider (stub, throws `.notImplemented`).

## WheelhouseTerminal (A)
`TerminalLink.swift`: TerminalLinkKind, TerminalLink, TerminalLinkHandling (+ default hover no-op), internal TerminalLinkDecode. `TerminalHost.linkHandler` (stored, unwired). `TerminalSurfaceView.onOpenLink/onHoverLink` (Terminal.swift, unwired).

## WheelhouseUI (C owns later edits)
`ReaderGlyph.swift` (expand/collapse: symbol, label, help, `shown(isFull:)`). `Tokens.swift` + `design/tokens.json`: synKeyword/String/Number/Comment/Type, diffAddBg/DelBg/AddFg/DelFg (default palette of contract 11.7).

## WheelhouseReader
- Links/ (A): `LinkTarget.swift` (LinkTarget, LinkIgnoreReason, FileProbeKind, FileProbing, FileManagerProbe stub, FakeFileProbe), `LinkResolver.swift`, `DefaultAppPolicy.swift`.
- Model/ (C): `ContentKind`, `ReaderTab.swift` (TabSource, ReaderViewMode, TabFailure, TabLoad, Freshness, ReaderTab, OutlineItem), `FileGrants.swift` (AssetToken, OpenOrigin, FileGrants), `ReaderSizeMachine.swift` (ReaderSize, ReaderSizeState), `ReaderGeometry.swift` (ReaderFrames, ReaderGeometry), `HTMLScan.swift` (ExternalRef, HTMLReport, HTMLScan), `Debouncer`, `ReaderLog`, `FileWatching.swift` (FileChange, FileWatching, FakeFileWatcher, FSEventsWatcher stub), `FileLoading.swift` (FileText, FileLoading, ReaderFileLoader stub, FileLoadError, FakeLoader), `ReaderModel`, `ReaderServices`.
- Bridge/ (B): `HostMessage.swift` (BridgeEnvelope, RenderKind, Show, Update, ScrollTo, ThemePayload, HostMessage, BridgeError), `WebMessage.swift` (WebMessage, BridgeCodec), `ReaderTheme.swift`.
- Web/ (B): `ReaderBridge.swift` (+ FakeReaderBridge), `WebReaderHost.swift` (ReaderWebView, WebReaderHost, ReaderWebContainer), `HTMLPreviewView.swift`, `URLOpening.swift` (+ FakeURLOpener).
- Resources/web: reader.html, reader.js, reader.css, diff.js, diff.css (placeholders). Placeholder.swift / PlaceholderTests deleted; `Tests/WheelhouseReaderTests/SeamSmokeTests.swift` added.

## WheelhouseShell
`KeyRouting.swift` (readerFocus -> readerCycleSize; readerOutline/NextTab/PreviousTab/ToggleDiff; `KeyContext.reader`, all rows `.run` for now), `ShellCommands.swift` (menu items for the new cases), `ShellModel.swift` (readerModels, readerSessionSlot, readerProjectSlot, readerWebHost, readerServices), `ShellModel+Reader.swift` (readerModel(forProject:), performReader, linkCwd, TerminalLinkHandling stubs), `Reader/*.swift` (comment-only placeholders). `keyContext` never returns `.reader` yet (C).
Existing tests changed only for: rename, `all.count` 23 -> 27, `KeyContext.allCases.count` 4 -> 5, totality row `(.reader, .run)`, four new chord rows in the table.

## Deviations from the contract (and why)
- `DiffAvailability` is `.changes(String)` (unlabelled) and lives in WheelhouseCore (DiffProviding returns it; WheelhouseCore cannot depend on WheelhouseReader). `DiffError` gains `.notImplemented` for the stub.
- `ReaderBridge` and `HostMessage.Render` : protocol is `@MainActor` (the real one owns a WKWebView); the enum is named `RenderKind` (avoids clashing with future `Render` names).
- Link types live in `Links/` (milestone doc ownership for A), not `Model/`.
- Added beyond the contract: `FileText`, `FileLoadError`, `ReaderFileLoader`, `FileManagerProbe`, `ReaderServices`, `FakeURLOpener`, `FakeDiffProvider`, `ReaderWebView`, `ReaderWebContainer`, `BridgeCodec`, `BridgeError`, `BridgeEnvelope`.
- `Debouncer`, `ReaderLog` APIs are my design (contract names only the behaviour); `ReaderLog.event(...)` takes an optional sink for tests.
- `ThemePayload.scheme` is a `String`. `ReaderTheme.make` takes WheelhouseUI `Theme` (the contract's "WheelhouseTheme").
- No `codeBg`/`selection`/`link` tokens added: use `panel`, `selected`, `text` when B builds the vars.
- `OpenOrigin` is `CaseIterable` so the "exactly three cases" test can enumerate.
