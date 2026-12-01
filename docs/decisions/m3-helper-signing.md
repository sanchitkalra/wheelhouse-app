# Ad-hoc signing of embedded helpers (M3)

**What:** the "Embed helpers" build phase in `project.yml` copies `wheelhoused`, `wheelhouse-hook`, `fake-agent` into `Wheelhouse.app/Contents/Helpers`, removing the old file first and then running `codesign --force --sign -` (ad-hoc, no identity, no certificate).

**Why:** overwriting a previously signed Mach-O in place leaves a stale cached signature; on Apple silicon the kernel then kills the helper at launch ("Code Signature Invalid"). This broke `wheelhoused` after a rebuild and looked like "no live state updates". `rm` + a fresh ad-hoc signature fixes it.

**Not** distribution signing: no Developer ID, no notarization, nothing is published. WHEELHOUSE_PLAN §11 ("never sign/publish") is about release signing, which stays a documented, unexecuted step for M7. Flagged to the user for confirmation.
