PKGS := WheelhouseCore WheelhouseIPC WheelhouseAgents WheelhouseTerminal WheelhouseUI WheelhouseReader WheelhouseShell
XB := xcodebuild -project Wheelhouse.xcodeproj -scheme Wheelhouse -destination 'platform=macOS' -derivedDataPath .build/xcode
.PHONY: sparkle-tools release bootstrap build test test-ui snapshots lint ghosttykit test-real soak
bootstrap:
	@command -v xcodegen >/dev/null || { echo "brew install xcodegen"; exit 1; }
	@command -v zig >/dev/null || echo "note: zig missing (needed from M1: brew install zig)"
	@[ ! -f .gitmodules ] || git submodule update --init
	xcodegen generate
build: bootstrap
	$(XB) build | tail -5
# A hung test must fail the run, not block it for hours: 10 minutes per package when `timeout`/`gtimeout` exists.
TMO := $(shell command -v timeout || command -v gtimeout)
test:
	@for p in $(PKGS); do (cd Packages/$$p && $(if $(TMO),$(TMO) 600 ,)swift test 2>&1 | tail -3) || { echo "$$p: tests failed or timed out"; exit 1; }; done
# XCUITest (needs a logged-in GUI session; the first run asks for Accessibility permission for the test runner)
test-ui: bootstrap
	$(XB) test -only-testing:WheelhouseUITests | tail -25
lint test-real soak:
	@echo "$@: not implemented yet (see WHEELHOUSE_PLAN.md Appendix D)"
ghosttykit:
	cd vendor/ghostty && zig build -Doptimize=ReleaseFast -Demit-xcframework=true -Dxcframework-target=native
	printf 'module GhosttyKit {\n  header "ghostty.h"\n  export *\n}\n' > vendor/ghostty/macos/GhosttyKit.xcframework/macos-arm64/Headers/module.modulemap
	@ls -d vendor/ghostty/macos/GhosttyKit.xcframework
snapshots:
	cd Packages/WheelhouseUI && WHEELHOUSE_SNAPSHOT_DIR=$(CURDIR)/artifacts/snapshots swift test
	cd Packages/WheelhouseShell && WHEELHOUSE_SNAPSHOT_DIR=$(CURDIR)/artifacts/snapshots swift test
	@ls artifacts/snapshots
# Draft GitHub Release from this Mac (docs/release.md). Creates no tag and pushes nothing.
release:
	./Tools/release.sh
# Sparkle's signing tools (generate_appcast, generate_keys), pinned to the version in project.yml, into .build/sparkle-tools
SPARKLE_VERSION := 2.10.1
sparkle-tools:
	rm -rf .build/sparkle-tools && mkdir -p .build/sparkle-tools
	cd .build/sparkle-tools && GH_TOKEN=$$(gh auth token --user sanchitkalra) gh release download $(SPARKLE_VERSION) --repo sparkle-project/Sparkle --pattern 'Sparkle-$(SPARKLE_VERSION).tar.xz' && tar -xf Sparkle-$(SPARKLE_VERSION).tar.xz
