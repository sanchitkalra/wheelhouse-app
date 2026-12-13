# Releasing

Contract: [`contracts/release.md`](contracts/release.md). Releases are built and published from the owner's Mac only (no CI). The app is ad-hoc signed (no Developer ID), updates are verified by Sparkle's EdDSA key.

## Cut a release

1. Bump `MARKETING_VERSION` (and `CURRENT_PROJECT_VERSION`, always +1) in `project.yml`. Commit, and push `main` (with your OK).
2. `make release`. It refuses to run unless the tree is clean and `HEAD == origin/main`. It builds Release, checks the helpers are signed, zips the app to `artifacts/release/Wheelhouse-X.Y.Z.zip` (+ `.sha256`), writes notes from the commit log since the last tag and creates a **draft** GitHub Release on `sanchitkalra/wheelhouse-app` using the personal `gh` account.
3. Open the draft on GitHub, edit the notes, and **Publish**. Publishing creates the `vX.Y.Z` tag.

Never publish from the work GitHub account. A draft has no tag, so a failed run leaves nothing to clean up on the git side (delete the draft on GitHub).

## First install from a download

The app is not notarized. After downloading in a browser, clear the quarantine once: `xattr -dr com.apple.quarantine /Applications/Wheelhouse.app` (or right-click → Open). Updates installed by Sparkle are not quarantined.

## Updates (Sparkle)

- The app checks `https://github.com/sanchitkalra/wheelhouse-app/releases/latest/download/appcast.xml` on launch and daily (App menu ▸ *Check for Updates…*, and *Check for Updates Automatically*). Debug builds never check.
- `make release` signs the appcast with the **EdDSA private key in your login keychain** (created with Sparkle's `generate_keys`; the public half is `SUPublicEDKey` in `project.yml`). **Back the key up** (`.build/sparkle-tools/bin/generate_keys -x ~/wheelhouse-sparkle-key`, keep it somewhere private, never in the repo): if it is lost, installed copies can no longer verify updates and you must reinstall by hand.
- `make sparkle-tools` fetches the pinned Sparkle tools into `.build/sparkle-tools` (the release script does it on demand).
- Installing with agents running asks first (*Later* is the default button; it installs at your next quit). wheelhoused is a child of the app, so the relaunch restarts it from the new bundle.
- Upgrade-test recipe used for M-R: two copies of the Release app with a different bundle id, `LSEnvironment` pointing WHEELHOUSE_DB/SOCKET at a temp dir, a plist `SUFeedURL` of `http://127.0.0.1:PORT/appcast.xml` (+ `NSAllowsLocalNetworking`), re-signed with `codesign --force --deep --sign -`, `generate_appcast --download-url-prefix http://127.0.0.1:PORT/`, then *Check for Updates…* from the old copy.
