# Wheelhouse documentation

Start with the one that matches your question.

| I want to know... | Read |
|---|---|
| What is this and why does it exist? | [why.md](why.md) |
| How do the pieces fit together? (processes, modules, state, approvals, data, security) | [architecture.md](architecture.md) |
| How was it built, tested and organized? | [how-its-built.md](how-its-built.md) |
| How do I build, run and debug it? How do I migrate an old Helm install? | [development.md](development.md) |
| The exact intended behavior and UI | [../WHEELHOUSE_PLAN.md](../WHEELHOUSE_PLAN.md) (behavior) and [../design/](../design) (visuals) |
| Where are we right now, and what's next? | [../PROGRESS.md](../PROGRESS.md), [../HANDOFF.md](../HANDOFF.md) |

## Reference material

| Folder | Contents |
|---|---|
| [contracts/](contracts) | Interface contracts written by the architect before implementation: `ipc.md` (wire protocol), `schema-v1.sql` (approved schema), `m2`...`m6` per milestone, `mt.md` (throwaway sessions, not built yet) |
| [decisions/](decisions) | Short decision records and per-milestone polish notes (what deviated from the design and why) |
| [milestones/](milestones) | One-page plan and acceptance checklist per milestone |
| [spike-report.md](spike-report.md) | The M1 go/no-go report with measurements |

## Precedence when documents disagree

1. The code and its tests.
2. The relevant contract in `contracts/`.
3. `WHEELHOUSE_PLAN.md` for behavior; `design/` frames for visuals.
4. These overview docs, `PROGRESS.md` and `HANDOFF.md`, which describe state at a point in time.

If you find a disagreement, fix the lower-precedence document in the same change.
