# IPC contract: helm-hook / Helm.app <-> helmd

Transport: Unix domain stream socket, mode 0600, directory 0700.
Path: `$HELM_SOCKET`, else `~/Library/Application Support/Helm/helmd.sock`.
Framing: one compact JSON object per line (`\n`). Unknown/malformed lines are skipped. Swift: `HelmIPC` (`Message`, `Server`, `Client`, `Connection`); daemon logic in `HelmDaemon`.

## Message (flat; omit unused fields)
`type` (required) + optional `sessionId, payload, tool, command, cwd, approvalId, decision, state, reason`.
`state` in `idle|done|working|error|waiting` (priority waiting > error > working > done > idle). `decision` in `allow|fallthrough`.

| type | direction | fields | notes |
|---|---|---|---|
| `event` | hook -> daemon | sessionId, payload | `payload` = raw hook stdin JSON as a string. Fire-and-forget, no reply. |
| `approvalRequest` | hook -> daemon | sessionId, payload (tool/command/cwd optional) | Daemon derives tool/command/cwd from payload. Reply: `approvalDecision`. Counts as a PermissionRequest event (state -> waiting). |
| `approvalDecision` | daemon -> hook | decision, approvalId?, sessionId | Not allowlisted: `fallthrough` immediately. Allowlisted: held until approve (`allow`), deny or timeout (`fallthrough`). |
| `subscribe` | UI -> daemon | - | Daemon replies with a snapshot of `stateChanged` + `approvalPending`, then pushes. |
| `stateChanged` | daemon -> subscribers | sessionId, state, reason? | Only when (state, reason) changes. |
| `approvalPending` | daemon -> subscribers | approvalId, sessionId, command | Show `approve` affordance. |
| `approvalResolved` | daemon -> subscribers | approvalId, sessionId, decision | Approve, deny or timeout. Clear the affordance. |
| `approve` / `deny` | UI -> daemon | approvalId | Deny maps to `fallthrough` (native prompt decides); there is no auto-deny. No-op if already resolved. |

## helm-hook behavior
- No `HELM_SESSION_ID` -> exit 0 silently (foreign Claude sessions untouched).
- Any event except PermissionRequest: send `event`, exit 0 at once. Daemon unreachable -> exit 0.
- PermissionRequest: send `approvalRequest`, wait up to `HELM_APPROVAL_TIMEOUT` seconds (default 30). On `allow` print exactly
  `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}`; everything else (fallthrough, timeout, EOF, error) prints nothing. Always exit 0. Never auto-approves on failure.

## helmd
Env: `HELM_DB` (SQLite file shared with the app; unset = memory-only, nothing persisted), `HELM_SOCKET`, `HELM_LOG` (JSONL append: events, state changes, approvals), `HELM_ALLOWLIST` (one exact command per line, re-read per request; no trimming, no globs, no prefix; only `Bash` tool), `HELM_APPROVAL_TIMEOUT` (hold time, default 30).
CLI: `helmd` (run), `helmd --watch`, `helmd --approve <id>`.
State map: SessionStart->idle, UserPromptSubmit->working, PermissionRequest/Notification(permission_prompt|elicitation_dialog)->waiting (idle_prompt ignored), Stop->done, SessionEnd->idle (error if reason == "error"), PostToolUse(file_path)->no change; allowed approval -> working.

## helmd persistence (M3)
With `HELM_DB` set, helmd (via `SessionSink`, HelmStore-backed) persists for each event whose `sessionId` is an existing `sessions` row; events for unknown ids are ignored entirely (no row, no state, no push). Per event: `setSessionState(state, reason)`, a `session_events` row (kind = `sessionStarted|working|needsPermission|needsInput|turnFinished|fileEdited|sessionEnded`; payload only `{"tool","command"}` / `{"file"}` / `{"reason"}`, never output or file contents), `SessionStart` -> `agent_session_id`, first `UserPromptSubmit` prompt (whitespace-collapsed, <= 60 chars) -> title only while it still starts with "Claude Code" or "Session ". helmd never sets `ended_at` (the app does).
Reasons (also in `stateChanged`, with or without a DB): permission -> `Permission · <command or tool>`; needsInput -> `Asked: <message>` (<= 120 chars). The first event of a session always pushes `stateChanged` even if (state, reason) is unchanged ("hooks are working").
