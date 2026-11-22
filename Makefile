PKGS := HelmCore HelmIPC HelmAgents HelmTerminal HelmUI HelmShell
XB := xcodebuild -project Helm.xcodeproj -scheme Helm -destination 'platform=macOS' -derivedDataPath .build/xcode
.PHONY: bootstrap build test snapshots lint ghosttykit test-real soak
bootstrap:
	@command -v xcodegen >/dev/null || { echo "brew install xcodegen"; exit 1; }
	@command -v zig >/dev/null || echo "note: zig missing (needed from M1: brew install zig)"
	@[ ! -f .gitmodules ] || git submodule update --init
	xcodegen generate
build: bootstrap
	$(XB) build | tail -5
test:
	@for p in $(PKGS); do (cd Packages/$$p && swift test 2>&1 | tail -3) || exit 1; done
lint test-real soak:
	@echo "$@: not implemented yet (see HELM_PLAN.md Appendix D)"
ghosttykit:
	cd vendor/ghostty && zig build -Doptimize=ReleaseFast -Demit-xcframework=true -Dxcframework-target=native
	printf 'module GhosttyKit {\n  header "ghostty.h"\n  export *\n}\n' > vendor/ghostty/macos/GhosttyKit.xcframework/macos-arm64/Headers/module.modulemap
	@ls -d vendor/ghostty/macos/GhosttyKit.xcframework
snapshots:
	cd Packages/HelmUI && HELM_SNAPSHOT_DIR=$(CURDIR)/artifacts/snapshots swift test
	cd Packages/HelmShell && HELM_SNAPSHOT_DIR=$(CURDIR)/artifacts/snapshots swift test
	@ls artifacts/snapshots
