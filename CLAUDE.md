# Wheelhouse
Native macOS (SwiftUI) agent-session orchestrator. Full spec: WHEELHOUSE_PLAN.md — read it first.

## Commands
make bootstrap | build | test | snapshots | lint | ghosttykit | test-real | soak

## Conventions
- Swift 6 toolchain, macOS 14+, SwiftUI + Observation. AppKit only where WHEELHOUSE_PLAN.md §4.1 allows.
- No force-unwraps or `try!` outside tests. No hard-coded colors or fonts: use WheelhouseUI tokens.
- Modules talk through protocols in docs/contracts/. Never import GhosttyKit outside WheelhouseTerminal.
- Files under ~300 lines; views small and composable; no business logic in views.
- Every state/shortcut/glyph has a test. UI work ends with `make snapshots` and a comparison to design/.
- Commit small, message = what + why. Never leave main red.

## Guardrails
See WHEELHOUSE_PLAN.md §11. Never touch ~/.claude, sign/publish/push, or add dependencies without asking.

## Workflow
Lead orchestrates subagents per WHEELHOUSE_PLAN.md §8. Update PROGRESS.md at the end of every milestone.
