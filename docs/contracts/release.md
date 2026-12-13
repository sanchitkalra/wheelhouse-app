# Contract: releases and updates (M-R)

Decided with the owner 2026-12-13.

- Audience: mostly the owner. Ad-hoc signed, not notarized (no Developer ID). Revisit if others will install it.
- Releases: GitHub Releases on `sanchitkalra/wheelhouse-app`, tags `vX.Y.Z`, one zip asset `Wheelhouse-X.Y.Z.zip` + `.sha256`. Built and published from the owner's Mac (`make release`, a draft; the owner publishes). No CI. The release guardrail (plan §11) is lifted for release work only; every push and publish still needs the owner's OK.
- Updater: **Sparkle** (dependency approved). Appcast signed with an EdDSA key kept in the owner's login keychain, never in the repo; the appcast is attached to the release so the feed URL is stable.
- UI: "Check for Updates…" in the app menu, automatic check on launch and daily (user toggle), small badge when an update is waiting.
- Install while agents run: warn ("N agents running; quitting closes their tabs") with **Install anyway** / **Later**. Sessions return as "Not running — Resume".
- Install must stop `wheelhoused` before the swap and start it from the new bundle; helpers must be re-signed inside the bundle (kernel kills stale signatures).
- Update traffic is allowed in the app (the no-network rule is the reader's); it carries no file contents or command output.
- Out of scope: Helm→Wheelhouse data migration, notarization, CI, DMG.

## Steps
1. Versioning + `make release` + docs (done 2026-12-13).
2. Sparkle + update service, menu item, badge, tests against a fake feed.
3. Warn/override flow + daemon restart.
4. Real build-to-build upgrade test with a local feed, then the first release (`v0.1.0`) run by the owner.
