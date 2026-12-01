# WheelhouseUI public API (M2)

`import WheelhouseUI` (depends on WheelhouseCore). Apply `.wheelhouseTheme()` ONCE at each root view/window content: it injects `Theme` for the current `colorScheme` (system by default) and the default UI font. Components read `@Environment(\.wheelhouseTheme)`; never hard-code colours/fonts, use `Theme`/`Fonts`/`Metrics`.
All components are pure values-in/closures-out; `now` is unix seconds passed by the caller (relative times are computed in `RelativeAge`).

## Tokens (Tokens.swift, mirrored in design/tokens.json and verified by a test)
- `Tok` (`.color`, `.hex`, `.contrast(on:)`), `Theme.dark/.light/.of(scheme)`; fields: chrome bg terminal reader panel hover selected border borderStrong text secondary muted muted2 accent accentFg accentBg accentLine working error. `@Environment(\.wheelhouseTheme)`.
- `Metrics`: sidebar 260, rail 48, titleBar 38, statusBar 24, row 26, tabs 34, reader 380, paneLabel 26, radiusWindow/Panel/Button/Chip, hairline, motion.
- `Fonts.ui/.uiMedium/.uiSmall`, `Fonts.mono`, `.monoSmall`, `Fonts.mono(size, medium:)`; `Fonts.monoAvailable` (bundled JetBrains Mono OFL registered at first use; else system monospaced).
- Accent is reserved for "needs you" (`SessionState.waiting` glyph, strip, count in rows). Primary buttons should be neutral (`text` on `bg`).

## Components (all `public`)
```swift
StateGlyph(_ state: SessionState, size: CGFloat = 10)      // shape+colour; working pulses 1.8s (static under Reduce Motion); VO label = state.spokenLabel
SessionState.glyphShape: GlyphShape; .spokenLabel; .glyphColor(Theme)
KeyHint(_ keys: String)
Chip(_ text: String, mono: Bool = false); AgentChip(_ agent: AgentID) /*CC CX Pi*/; RepoChip(_ name: String)
AgentID.chipText, .displayName
SegmentedTabs(_ items: [SegmentedTabs.Item], selection: Binding<String>)
  Item(id:, title:, count: Int? = nil, systemImage: String? = nil)
ProjectRowView(_ row: SidebarSnapshot.ProjectRow, isSelected: Bool = false, now: Int, action: () -> Void = {})
  // 26px fixed height; one glyph; number only if needsCount >= 2 (ProjectRowView.showsCount)
RepoHeaderView(name: String, liveCount: Int, isExpanded: Binding<Bool>)   // "payments-service · 3 live"
ArchiveRow(count: Int, action: () -> Void = {})                           // "Archive · 143"
TodoRowView(_ todo: Todo, repoName: String? = nil, now: Int, onToggle: () -> Void = {})
ActionRow(_ title: String, systemImage: String, hint: String? = nil, action: () -> Void = {})  // "Add todo", "New project ⌘N", "Manager"
NeedsYouStrip(_ items: [SidebarSnapshot.NeedsYouItem], now: Int, onSelect: (NeedsYouItem) -> Void = { _ in })  // 3 rows + "+N more · name", count, ⌘U; renders nothing if empty
EmptyState(title: String, message: String, systemImage: String = "tray")
RailBadge(name: String, state: SessionState, isSelected: Bool = false, action: () -> Void = {})  // RailBadge.initials(_:)
RailRepoLabel(_ text: String)                                              // separator + tiny repo label
StatusBarInfo(repo:, branch:, ahead:, agent:, model:, sessionTitle:, state:, stateText:, tokens:, cost:)  // all optional
StatusBarView(_ info: StatusBarInfo)                                       // 24px
RelativeAge.string(since:now:)                                             // "now" "5m" "3h" "2d"
```
Rows are `Button`s with hover/pressed/selected backgrounds (no layout change). The sidebar container (260pt, `chrome` bg, 8pt padding), title bar, tabs and panes are composed by the shell; `ComponentSheet` shows a reference composition.

## Snapshots
```swift
@MainActor WheelhouseSnapshot.render<V: View>(_ view: V, size: CGSize, scheme: ColorScheme) throws -> Data   // PNG, 2x, themed chrome bg, motion frozen
WheelhouseSnapshot.outputDirectory() -> URL    // $WHEELHOUSE_SNAPSHOT_DIR or <repo>/artifacts/snapshots
ComponentSheet(now:) ; ComponentSheet.size
```
`swift test` in Packages/WheelhouseUI writes `components-dark.png` / `components-light.png`.

## Deviations from the canvas (contrast >= 4.5:1 for text on chrome/bg/panel/hover/selected)
Dark `muted` #8f9299 -> #969aa1 (4.41 on selected); light `muted` #686b72 -> #62656c (4.17 on selected). `muted2` is decorative only (not for text). `working`/`error` are glyph-only colours (>= 3:1 checked, not used for small text).
