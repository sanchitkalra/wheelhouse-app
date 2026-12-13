# Releasing

Contract: [`contracts/release.md`](contracts/release.md). Releases are built and published from the owner's Mac only (no CI). The app is ad-hoc signed (no Developer ID), updates are verified by Sparkle's EdDSA key.

## Cut a release

1. Bump `MARKETING_VERSION` (and `CURRENT_PROJECT_VERSION`, always +1) in `project.yml`. Commit, and push `main` (with your OK).
2. `make release`. It refuses to run unless the tree is clean and `HEAD == origin/main`. It builds Release, checks the helpers are signed, zips the app to `artifacts/release/Wheelhouse-X.Y.Z.zip` (+ `.sha256`), writes notes from the commit log since the last tag and creates a **draft** GitHub Release on `sanchitkalra/wheelhouse-app` using the personal `gh` account.
3. Open the draft on GitHub, edit the notes, and **Publish**. Publishing creates the `vX.Y.Z` tag.

Never publish from the work GitHub account. A draft has no tag, so a failed run leaves nothing to clean up on the git side (delete the draft on GitHub).

## First install from a download

The app is not notarized. After downloading in a browser, clear the quarantine once: `xattr -dr com.apple.quarantine /Applications/Wheelhouse.app` (or right-click → Open). Updates installed by Sparkle are not quarantined.
