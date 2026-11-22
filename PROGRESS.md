# Progress

## M-S Setup — done
- Repo layout, project.yml (XcodeGen), 5 empty packages, Makefile, CLAUDE.md, 5 subagents (.claude/agents), fake-agent stub, design/ frames 1–8.
- `make bootstrap build test` passes; app launches a blank window.
- Design frames split from the PDF (design/*.png, 110 dpi); PDF page order = plan numbering.

## M1 Spike — done, awaiting go/no-go (🛑 gate)
See docs/spike-report.md. Recommendation: proceed. Needs a human visual pass on the terminal (colors, scrollback, mouse, resize, paste) and a decision on the open items there.

## M2 Foundation — done (review blockers fixed)
- HelmCore: models, GRDB store, schema v1 (approved SQL), sidebar snapshot. HelmUI: tokens (muted nudged for 4.5:1), components, snapshot helper. HelmShell: title bar, 3 panes, rail, status bar, persisted layout, shortcuts as menu key equivalents. Debug-only "Load sample data" (uses helm-debug.sqlite).
- `make test` green (HelmCore 27, IPC 16, HelmUI 7, HelmShell 9, …); Debug + Release build; `make snapshots` → artifacts/snapshots, compared to frames 1 and 7 (docs/decisions/m2-polish.md).
- Not verified by hand: window drag/traffic-light inset, clicking through Debug menu and shortcuts in the running app.

## Next: M3 Live sessions

## Open questions
- None (§13 defaults confirmed by user: "do everything yourself").
