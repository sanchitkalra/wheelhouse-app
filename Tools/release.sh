#!/bin/bash
# Builds the Release app, zips it and creates a DRAFT GitHub Release (docs/release.md, contract docs/contracts/release.md).
# Nothing is tagged or pushed: a draft release has no tag until you publish it on GitHub. Run it yourself from the repo root.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=sanchitkalra/wheelhouse-app
export GH_TOKEN="${GH_TOKEN:-$(gh auth token --user sanchitkalra)}"   # personal account only, never the work one

[ -z "$(git status --porcelain)" ] || { echo "working tree is not clean"; exit 1; }
git fetch -q origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "HEAD must equal origin/main (push first, a draft release targets a pushed commit)"; exit 1; }

make bootstrap >/dev/null
xcodebuild -project Wheelhouse.xcodeproj -scheme Wheelhouse -destination 'platform=macOS' \
  -configuration Release -derivedDataPath .build/xcode-rel clean build | tail -3
APP=.build/xcode-rel/Build/Products/Release/Wheelhouse.app
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
TAG="v$VERSION"
git ls-remote --exit-code --tags origin "$TAG" >/dev/null 2>&1 && { echo "tag $TAG already exists on GitHub: bump MARKETING_VERSION in project.yml"; exit 1; }

# every helper must be ad-hoc signed inside the bundle or the kernel kills it at launch
for h in "$APP"/Contents/Helpers/*; do codesign --verify "$h" || { echo "helper $h is not signed"; exit 1; }; done

OUT=artifacts/release; mkdir -p "$OUT"; ZIP="$OUT/Wheelhouse-$VERSION.zip"; rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
( cd "$OUT" && shasum -a 256 "Wheelhouse-$VERSION.zip" > "Wheelhouse-$VERSION.zip.sha256" )

PREV=$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null || true)
{ echo "## Wheelhouse $VERSION"; echo; git log --no-merges --format='- %s' ${PREV:+$PREV..}HEAD | sed 's/ *Co-Authored-By.*//' | head -50; } > "$OUT/notes-$VERSION.md"

gh release create "$TAG" --repo "$REPO" --draft --target "$(git rev-parse HEAD)" --title "Wheelhouse $VERSION" \
  --notes-file "$OUT/notes-$VERSION.md" "$ZIP" "$ZIP.sha256"
echo "Draft release $TAG created. Review it on GitHub, then publish it."
