# IPC contract: wheelhouse-hook / Wheelhouse.app <-> wheelhoused

Transport: Unix domain stream socket, mode 0600, directory 0700.
Path: `$WHEELHOUSE_SOCKET`, else `~/Library/Application Support/Wheelhouse/wheelhoused.sock`.
Framing: one compact JSON object per line (`\n`). Unknown/malformed lines are skipped. Swift: `WheelhouseIPC` (`Message`, `Server`, `Client`, `Connection`); daemon logic in `WheelhouseDaemon`.

## Message (flat; omit unused fields)
`type` (required) + optional `sessionId, payload, tool, command, cwd, approvalId, decision, state, reason, expiresAt` (unix seconds).
`state` in `idle|done|working|error|waiting` (priority waiting > error > working > done > idle). `decision` in `allow|fallthrough`.

| type | direction | fields | notes |
|---|---|---|---|
| `event` | hook -> daemon | sessionId, payload | `payload` = raw hook stdin JSON as a string. Fire-and-forget, no reply. |
| `approvalRequest` | hook -> daemon | sessionId, payload (tool/command/cwd optional) | Daemon derives tool/command/cwd from payload. Reply: `approvalDecision`. Counts as a PermissionRequest event (state -> waiting). |
| `approvalDecision` | daemon -> hook | decision, approvalId?, sessionId | Not allowlisted (or any error): `fallthrough` immediately. Allowlisted: held until approve (`allow`), deny, timeout, supersede (`fallthrough`). |
| `subscribe` | UI -> daemon | - | Daemon replies with a snapshot of `stateChanged` + still-pending `approvalPending` (with `expiresAt`, `cwd`), then pushes. Clients clear their approval set before subscribing and on disconnect. |
| `stateChanged` | daemon -> subscribers | sessionId, state, reason? | Only when (state, reason) changes. |
| `approvalPending` | daemon -> subscribers | approvalId, sessionId, tool, command, cwd?, expiresAt | Only for `Bash` whose exact command is an `approval_rules` row, after the `pending_approvals` row was written. |
| `approvalResolved` | daemon -> subscribers | approvalId, sessionId?, decision, reason | `reason` in `approved|dismissed|timeout|hookGone|superseded|revoked|stale`. `stale` goes only to the sender of an `approve`/`deny` with an unknown id or a mismatching `command`. Clear the affordance. |
| `approve` | UI -> daemon | approvalId, **command** | `command` must be byte-equal to the pending command (the exact text the user saw); missing/unequal = ignored, reply `stale`. |
| `deny` | UI -> daemon | approvalId | Maps to `fallthrough` (native prompt decides; DB records `deny`); there is no auto-deny. Unknown/resolved id: `stale`. |

## wheelhouse-hook behavior
- No `WHEELHOUSE_SESSION_ID` -> exit 0 silently (foreign Claude sessions untouched).
- Any event except PermissionRequest: send `event`, exit 0 at once. Daemon unreachable -> exit 0.
- PermissionRequest: send `approvalRequest`, wait up to `clamp(WHEELHOUSE_APPROVAL_TIMEOUT, 0.1, 35)` seconds (default 30; unparseable = 30), polling a monotonic clock. On `allow` print exactly
  `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}`; everything else (fallthrough, timeout, EOF, error) prints nothing (a reply that is not one complete valid `approvalDecision` line prints nothing). Always exit 0. Never auto-approves on failure.

## wheelhoused
Env: `WHEELHOUSE_DB` (SQLite file shared with the app; unset = memory-only, nothing persisted), `WHEELHOUSE_SOCKET`, `WHEELHOUSE_LOG` (JSONL append: events, state changes, approvals), `WHEELHOUSE_APPROVAL_TIMEOUT` (the hook's wait T, default 30; wheelhoused holds `max(0.5, T-2)`), `WHEELHOUSE_ALLOWLIST` (legacy memory-only mode: one exact command per line, re-read per request; **ignored when `WHEELHOUSE_DB` is set**).
Allowlist with `WHEELHOUSE_DB`: `approval_rules` rows (`Bash`, `exact`), read fresh on every request (<= 1 s; any error = fall through). No IPC adds rules. Unresolved `pending_approvals` rows are expired at start (never replayed).
Resolution is single-winner (`approved|dismissed|timeout|hookGone|superseded`): a newer request for the session, or UserPromptSubmit/Stop/SessionEnd/SessionStart, supersedes; Notification does not; the held connection closing = `hookGone`.
CLI: `wheelhoused` (run), `wheelhoused --watch`, `wheelhoused --approve <id>` (subscribes, learns the command from the snapshot, echoes it).
State map: SessionStart->idle, UserPromptSubmit->working, PermissionRequest/Notification(permission_prompt|elicitation_dialog)->waiting (idle_prompt ignored), Stop->done, SessionEnd->idle (error if reason == "error"), PostToolUse(file_path)->no change; allowed approval -> working.

## wheelhoused persistence (M3)
With `WHEELHOUSE_DB` set, wheelhoused (via `SessionSink`, WheelhouseStore-backed) persists for each event whose `sessionId` is an existing `sessions` row; events for unknown ids are ignored entirely (no row, no state, no push). Per event: `setSessionState(state, reason)`, a `session_events` row (kind = `sessionStarted|working|needsPermission|needsInput|turnFinished|fileEdited|sessionEnded`; payload only `{"tool","command"}` / `{"file"}` / `{"reason"}`, never output or file contents), `SessionStart` -> `agent_session_id`, first `UserPromptSubmit` prompt (whitespace-collapsed, <= 60 chars) -> title only while it still starts with "Claude Code" or "Session ". wheelhoused never sets `ended_at` (the app does).
Reasons (also in `stateChanged`, with or without a DB): permission -> `Permission · <command or tool>`; needsInput -> `Asked: <message>` (<= 120 chars). The first event of a session always pushes `stateChanged` even if (state, reason) is unchanged ("hooks are working").
