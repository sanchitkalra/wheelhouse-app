# Child exit codes (M3)
Ghostty does not report a child's exit code on macOS (see `Surface.zig` childExited), so `TerminalSurfaceView.onChildExit` usually gets `nil`.
Decision: a session ends as `error` when the exit code is non-zero OR wheelhoused already stored `error` from a SessionEnd(error) hook; otherwise `idle`. A crashed agent that sends no hook will show as ended/idle, not red.
Revisit in M7 (e.g. own the PTY, or poll the child pid).
