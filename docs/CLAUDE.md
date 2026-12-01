# Working in docs/

- Index and precedence rules: README.md in this folder. Overview docs (`why.md`, `architecture.md`, `how-its-built.md`, `development.md`) describe the system; **contracts** in `contracts/` are authoritative for interfaces and the code wins over both.
- Contracts and decisions are written by the `architect` agent; don't rewrite history there. Add a new decision record (`decisions/<milestone>-<topic>.md`) instead of editing an old one, unless fixing a factual error.
- `contracts/schema-v1.sql` is user-approved. Never edit it; a schema change is a new forward-only migration surfaced to the user first.
- When behavior changes, update in the same change: the contract, `architecture.md` if the shape changed, `WHEELHOUSE_PLAN.md` only if the user agreed the scope changed, and `PROGRESS.md` at milestone end.
- Style: plain, specific, short. State facts that were verified; mark anything unverified as such. No marketing language. Tables for comparisons, ASCII diagrams for flows (they diff well).
- Keep employer names, work emails, customer data and secrets out of docs and fixtures; this repo is public.
- Use the product name Wheelhouse. "Helm" appears only when describing the rename or migrating an old install.
