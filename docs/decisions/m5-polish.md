# M5 polish: deliberate deviations from design/3-palette.png and design/2-split.png

## Command bar
- Mode chips row (`Actions` / `find:` / `Manager`, "switch mode") is hidden, and the placeholder reads `Jump to a project or run an action`: Manager and find mode are post-v1 (m5.md 2).
- No `Create watcher` row (post-v1). Rows are 36 px (contract), not the canvas's ~34 px; selection never changes row height. Only the highlighted Needs-you row grows, by its command block.
- Keeps a `borderStrong` hairline around the panel in addition to the NSPanel shadow: dark-on-dark needs an edge the canvas gets from its backdrop dim.
- Section headers are medium weight (canvas reads semibold) at 11 px with 0.6 tracking; the Needs-you count is plain text, not a pill.
- Permission rows show `reasonText` in the UI font, not mono as the canvas does (engine text, not changed here).
- The `allowlisted` chip is filled (shared `Chip`), the canvas outlines it.

## Approval bar
- Anchored to the top of the pane (m5.md 3), not the bottom as in plan 3.4; tint + `accentLine` hairline, no shadow. Approve is neutral filled, not accent.
- The command block gets a `border` hairline: in light `terminal` equals `panel`, so the fill alone is invisible.
- Command block uses ScrollView + max 96 pt (about 5 lines) instead of ViewThatFits, which kept a 96 pt slot even for one-line commands when a flexible ScrollView was a candidate.

## Sheets and snapshots
- `wheelhouseFreezeMotion` switches the approval bar, rules sheet and always-allow sheet to static layouts (ImageRenderer cannot draw ScrollView): the 96/120 pt caps are not exercised in snapshots.
- Always-allow command block also gets a `border` hairline (same light-mode reason).
