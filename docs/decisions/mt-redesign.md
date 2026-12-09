# M-T redesign: Throwaway = a project in the repo's main worktree (2026-12-10)

**Status:** accepted (user decision). Supersedes the Scratch-folder design kept for history in `mt-scratch-folder-design-superseded.md` and `mt-milestone-scratch-superseded.md`. Binding spec: `docs/contracts/mt.md`.

## What changed
| | Old (Scratch) | New (Throwaway) |
|---|---|---|
| Where it runs | a fresh temp folder per session under a root beside the DB | the repo's main worktree (`repos.path`) |
| Rows | one reserved repo + one reserved project | one reserved project per repo, id `throwaway:<repoID>` |
| Belongs to | no repo (repo-less quick sessions) | a specific repo |
| Wheelhouse deletes files | yes (folder cleanup, Clear scratch, orphans) | never |
| Schema | unchanged | unchanged |

## Why
- The user wants a quick session **with the repo's context** (its CLAUDE.md, history, files), not an empty folder. Repo-less sessions were not needed.
- The old design's size and risk came from deleting folders (symlinks, `..`, orphans, consent toggles, ten invariants, a Clear sheet, a folder root, per-folder trust prompts). Not creating folders removes that whole surface.

## What it costs, and the mitigation
- The risk moves from "deleting the wrong folder" to "touching the user's main checkout". Mitigations (contract T3, T4, T6): three layers refuse any worktree removal, archive or branch delete for a throwaway or the main path; git use is read-only (branch name and dirty status); a non-blocking chip warns when the checkout is dirty.
- A throwaway session edits the real checkout, so it is not isolated from other work in that checkout. Accepted; two concurrent sessions are allowed without a lock.

## Non-obvious choices (details in mt.md section 9)
- **Identity by reserved id only**, because `projects` has no unique path and a flag would need a schema change.
- **Behaviour reads `repos.path`**, with `worktree_path` kept as a repaired mirror, so relocating a repo cannot strand a throwaway.
- **Moved sessions keep their cwd** (re-parent only): resume is cwd-keyed, so re-pointing would orphan agent history.
- **Todos never link** to a throwaway, enforced in the store because the UI has many link routes.
- **Rejected:** a new worktree or branch per throwaway (heavy, the user did not ask); a `kind` column (schema change); auto-deleting the throwaway row when empty (the row is tiny and stable; the empty-session rule already discards the session).
