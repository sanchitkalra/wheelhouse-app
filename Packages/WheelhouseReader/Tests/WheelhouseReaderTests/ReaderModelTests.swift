import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseReader

// docs/contracts/m6.md 4.2 / 4.3. The 4.4 state machine rows are in TabStateTests.
@MainActor @Suite struct ReaderModelTests {
    @Test func openFocusesExistingTabAndSetsPendingLine() {
        let r = ModelRig()
        let a = r.open("/work/proj/a.md", line: 5)
        #expect(r.tab(a)?.pendingLine == 5)
        let b = r.open("/work/proj/b.md")
        #expect(r.model.activeID == b)
        let again = r.open("/work/proj/a.md", line: 9)
        #expect(again == a, "same canonical path = same tab")
        #expect(r.model.tabs.count == 2 && r.model.activeID == a)
        #expect(r.tab(a)?.pendingLine == 9, "applies the new line")
    }
    @Test func openingTheSamePathFiftyTimesIsOneTab() {
        let r = ModelRig()
        for i in 0..<50 { r.open("/work/proj/a.md", line: i + 1) }
        #expect(r.model.tabs.count == 1)
    }
    @Test func newTabOpensRightOfActive() {
        let r = ModelRig()
        r.open("/work/proj/a.md"); r.open("/work/proj/b.md"); let c = r.open("/work/proj/c.md")
        #expect(r.paths() == ["/work/proj/a.md", "/work/proj/b.md", "/work/proj/c.md"], "opening order")
        r.model.activate(r.model.tabs[0].id)
        r.open("/work/proj/d.md")
        #expect(r.paths() == ["/work/proj/a.md", "/work/proj/d.md", "/work/proj/b.md", "/work/proj/c.md"], "to the right of the active tab")
        #expect(r.model.activeID == r.model.tabs[1].id)
        _ = c
    }
    @Test func openActivatesTheNewTab() {
        let r = ModelRig()
        let a = r.open("/work/proj/a.md")
        #expect(r.model.activeID == a)
        let b = r.open("/work/proj/b.md")
        #expect(r.model.activeID == b)
    }
    @Test func closeActivatesNeighbour() {
        let r = ModelRig()
        let a = r.open("/work/proj/a.md"), b = r.open("/work/proj/b.md"), c = r.open("/work/proj/c.md")
        r.model.activate(b!)
        r.model.close(a!)
        #expect(r.model.activeID == b, "closing an inactive tab leaves the active one")
        r.model.close(b!)
        #expect(r.model.activeID == c, "the neighbour")
        r.model.close("no-such-tab")
        #expect(r.model.tabs.count == 1)
        r.model.close(c!)
        #expect(r.model.tabs.isEmpty && r.model.activeID == nil)
    }
    @Test func closingTheLastTabOfSeveralActivatesPrevious() {
        let r = ModelRig()
        let a = r.open("/work/proj/a.md"), b = r.open("/work/proj/b.md")
        r.model.close(b!)
        #expect(r.model.activeID == a)
    }
    @Test func nextAndPreviousCycleAndWrap() {
        let r = ModelRig()
        let a = r.open("/work/proj/a.md"), b = r.open("/work/proj/b.md"), c = r.open("/work/proj/c.md")
        r.model.activate(a!)
        r.model.next(); #expect(r.model.activeID == b)
        r.model.next(); #expect(r.model.activeID == c)
        r.model.next(); #expect(r.model.activeID == a, "wraps")
        r.model.previous(); #expect(r.model.activeID == c, "wraps backwards")
        r.model.previous(); #expect(r.model.activeID == b)
        let solo = ModelRig(); let s = solo.open("/work/proj/s.md")
        solo.model.next(); solo.model.previous()
        #expect(solo.model.activeID == s, "one tab: no-op")
        let none = ModelRig(); none.model.next(); none.model.previous(); #expect(none.model.activeID == nil)
    }
    @Test func activateUnknownTabIsIgnored() {
        let r = ModelRig()
        let a = r.open("/work/proj/a.md")
        r.model.activate("nope")
        #expect(r.model.activeID == a)
    }
    @Test func webAndIgnoredNeverCreateATab() {
        let r = ModelRig()
        #expect(r.model.open(.web(URL(string: "https://example.com")!), origin: .terminalLink, worktree: nil) == nil)
        for reason in [LinkIgnoreReason.unsupportedScheme, .notFound, .notRegularFile, .empty, .tooLong] {
            #expect(r.model.open(.ignored(reason), origin: .readerLink, worktree: nil) == nil)
        }
        #expect(r.model.tabs.isEmpty && r.model.activeID == nil && r.watcher.watched.isEmpty)
    }
    @Test func tabIdsAreStableAndUnique() {
        let r = ModelRig()
        let ids = (0..<20).map { r.open("/work/proj/f\($0).md")! }
        #expect(Set(ids).count == 20)
        #expect(r.model.tabs.map(\.id) == ids)
    }
    @Test func perProjectIsolation() {
        // one ReaderModel per project: tabs, grants and watchers are independent
        let p1 = ModelRig(), p2 = ModelRig()
        p1.open("/work/proj/a.md")
        #expect(p2.model.tabs.isEmpty && !p2.grants.isGranted("/work/proj/a.md"))
        p2.open("/work/proj/b.md")
        p1.model.close(p1.model.tabs[0].id)
        #expect(p2.paths() == ["/work/proj/b.md"])
    }
    @Test func clearProjectDropsEveryTab() {
        let r = ModelRig()
        r.open("/work/proj/a.md"); r.open("/work/proj/b.md")
        r.model.clear(project: "p1")
        #expect(r.model.tabs.isEmpty && r.model.activeID == nil)
        #expect(!r.grants.isGranted("/work/proj/a.md") && !r.grants.isGranted("/work/proj/b.md") && r.watcher.watched.isEmpty)
    }
    @Test func availableModesTable() {
        let M = ReaderTab.availableModes
        #expect(M(.markdown, false) == [.content, .source])
        #expect(M(.markdown, true) == [.content, .source, .diff])
        #expect(M(.html, false) == [.content, .source])
        #expect(M(.html, true) == [.content, .source, .diff])
        #expect(M(.code(language: "swift"), false) == [.content])
        #expect(M(.code(language: "swift"), true) == [.content, .diff])
        for k in [ContentKind.image, .binary, .tooLarge(bytes: 6_000_000)] {
            #expect(M(k, false) == [.content] && M(k, true) == [.content], "\(k): never a Source or Diff toggle")
        }
    }
    @Test func setModeOnlyAcceptsAvailableModes() async {
        // AMBIGUOUS (notes): the contract disables the toggle in the UI; the stricter reading is that the model refuses too.
        let r = ModelRig()
        let md = r.open("/work/proj/a.md")
        r.model.setMode(.source, for: md!)
        #expect(r.tab(md)?.mode == .source)
        r.model.setMode(.content, for: md!)
        #expect(r.tab(md)?.mode == .content)
        #expect(await waitFor { r.tab(md)?.hasDiff == DiffAvailability.none })
        r.model.setMode(.diff, for: md!)
        #expect(r.tab(md)?.mode == .content, "no changes against base: Diff is not available")
        let code = r.open("/work/proj/a.swift", text: "let a = 1\n")
        r.model.setMode(.source, for: code!)
        #expect(r.tab(code)?.mode == .content, "code has no Source mode")
        r.model.setMode(.source, for: "no-such-tab")
    }
    @Test func recordScrollHasNoSideEffects() async {
        let r = ModelRig()
        let a = r.open("/work/proj/a.md")
        #expect(await r.ready(a))
        let before = r.tab(a)!, loads = r.loader.loads.count, calls = r.diffs.calls.count
        r.model.recordScroll(tabID: a!, y: 480, fraction: 0.37)
        var expected = before; expected.scrollY = 480; expected.scrollFraction = 0.37
        #expect(r.tab(a) == expected, "only scrollY and scrollFraction change (no freshness, load, mode or pendingLine change)")
        #expect(r.loader.loads.count == loads && r.diffs.calls.count == calls)
        r.model.recordScroll(tabID: "nope", y: 1, fraction: 1)
        #expect(r.model.tabs.count == 1)
    }
    @Test func scrollRestoredOnReactivate() async {
        let r = ModelRig()
        let a = r.open("/work/proj/a.md"), b = r.open("/work/proj/b.md")
        r.model.recordScroll(tabID: a!, y: 700, fraction: 0.5)
        r.model.recordScroll(tabID: b!, y: 20, fraction: 0.01)
        r.model.activate(a!); r.model.activate(b!); r.model.activate(a!)
        #expect(r.tab(a)?.scrollY == 700 && r.tab(a)?.scrollFraction == 0.5)
        #expect(r.tab(b)?.scrollY == 20)
    }
    @Test func outlineIsPlainObservableState() {
        let r = ModelRig()
        r.model.outline = [OutlineItem(id: "plan", level: 1, title: "Plan")]
        #expect(r.model.outline.map(\.id) == ["plan"])
    }
    @Test func tabsHoldNoFileContent() {
        // "tabs hold NO file content": nothing on ReaderTab can carry the text (checked structurally on its printed form)
        let r = ModelRig()
        r.open("/work/proj/a.md", text: "UNIQUE-BODY-TEXT-123")
        #expect(!String(describing: r.model.tabs).contains("UNIQUE-BODY-TEXT-123"))
    }
}
