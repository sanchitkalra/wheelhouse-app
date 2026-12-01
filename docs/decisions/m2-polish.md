# M2 polish: shell snapshot vs design frames

Compared shell-dark/light.png with design/1-main.png and 7-light.png (chrome only; scale 1650/1440 for frames).

Fixed: sidebar list indent matched to frames (project/archive rows leading 30 -> 26, repo header padding 10 -> 6, list inset -1 so row hover/selected bg is slightly wider than the needs-you strip, as in the frames).

Deliberate deviations:
- Footer "Manager" button omitted: Manager is hidden in v1 (WHEELHOUSE_PLAN.md); footer shows only "New project".
- Traffic lights are not drawn in snapshots (ImageRenderer has no window chrome); the 70pt spacer reserves them.
- Repo header name renders ~4% wider than the frame (12.5 token vs ~12 in the frame); no 12pt token exists, kept on Fonts.size.
- Reader/terminal content differences (checkbox list, inline-code chips, syntax colouring, scrolled-off first line) are content, not chrome, and out of scope for M2.
- muted tokens nudged from canvas for 4.5:1 on selected rows (see Tokens.swift / tokens.json).

Verified by code: hover/selected/pressed only change a background fill (RowButtonStyle, ShellIconButton), never frame/padding, so row height stays Metrics.row (26). All icon-only buttons use ShellIconButton or carry .help + .accessibilityLabel.
