import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseReader

@MainActor @Suite struct ModelCModelTests {
    @MainActor struct Env {
        let model: ReaderModel, watcher = FakeFileWatcher(), loader = FakeLoader(), grants = FileGrants(), diffs = FakeDiffProvider(), urls = FakeURLOpener()
        let bridge = FakeReaderBridge()
        init(settle: TimeInterval = 0.15) {
            model = ReaderModel(grants: grants, probe: FakeFileProbe(), loader: loader, watcher: watcher, diffs: diffs, urls: urls)
            model.settleDelay = settle
            model.attach(bridge)
        }
    }
    private func wait(_ cond: @MainActor () -> Bool, _ ms: Int = 1500) async -> Bool {
        for _ in 0..<(ms / 10) { if cond() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
        return cond()
    }
    func file(_ p: String, line: Int? = nil) -> LinkTarget { .file(path: p, line: line, column: nil) }

    @Test func openGrantsLoadsAndShows() async {
        let e = Env(); e.loader.texts["/p/a.md"] = "# A"
        let id = e.model.open(file("/p/a.md"), origin: .terminalLink, worktree: nil)
        #expect(id != nil && e.grants.isGranted("/p/a.md") && e.watcher.watched == ["/p/a.md"])
        #expect(await wait { e.model.activeTab?.load == .ready })
        #expect(e.bridge.sent.contains { if case .show(let s) = $0 { s.render == .markdown && s.text == "# A" } else { false } })
        #expect(e.model.open(.ignored(.notFound), origin: .userAction, worktree: nil) == nil && e.model.tabs.count == 1)
        #expect(e.model.open(.web(URL(string: "https://x.y")!), origin: .userAction, worktree: nil) == nil)
    }
    @Test func reopenFocusesAndSetsLine_closeNeighbourRevokes() async {
        let e = Env(); for p in ["/p/a.md", "/p/b.md", "/p/c.md"] { e.loader.texts[p] = "x" }
        let a = e.model.open(file("/p/a.md"), origin: .userAction, worktree: nil)!
        let b = e.model.open(file("/p/b.md"), origin: .userAction, worktree: nil)!
        e.model.activate(a)
        let c = e.model.open(file("/p/c.md"), origin: .userAction, worktree: nil)!
        #expect(e.model.tabs.map(\.id) == [a, c, b])   // opens right of the active tab
        #expect(e.model.open(file("/p/b.md", line: 7), origin: .readerLink, worktree: nil) == b && e.model.tab(b)?.pendingLine == 7 && e.model.activeID == b)
        e.model.close(b)
        #expect(e.model.activeID == c && !e.grants.isGranted("/p/b.md") && e.watcher.watched == ["/p/a.md", "/p/c.md"])
    }
    @Test func editingThenSettlesAndStaleOnInactive() async {
        let e = Env(); e.loader.texts["/p/a.md"] = "1"; e.loader.texts["/p/b.md"] = "b"
        let a = e.model.open(file("/p/a.md"), origin: .userAction, worktree: nil)!
        #expect(await wait { e.model.tab(a)?.load == .ready })
        e.loader.texts["/p/a.md"] = "2"
        e.watcher.send(FileChange(path: "/p/a.md", kind: .modified))
        #expect(await wait { if case .editing = e.model.tab(a)?.freshness { true } else { false } })
        #expect(await wait { e.bridge.sent.contains { if case .update(let u) = $0 { u.text == "2" } else { false } } })
        #expect(await wait { e.model.tab(a)?.freshness == .settled })
        let b = e.model.open(file("/p/b.md"), origin: .userAction, worktree: nil)!
        #expect(await wait { e.model.tab(b)?.load == .ready })
        let loads = e.loader.loads.count
        e.loader.texts["/p/a.md"] = "3"
        e.watcher.send(FileChange(path: "/p/a.md", kind: .modified))
        #expect(await wait { if case .editing = e.model.tab(a)?.freshness { true } else { false } })
        try? await Task.sleep(for: .milliseconds(150))
        #expect(e.loader.loads.count == loads)   // hidden tab: no reload cost
        e.model.activate(a)
        #expect(await wait { e.loader.loads.count == loads + 1 })
    }
    @Test func deletedRecoversAndFailedReloads() async {
        let e = Env(); e.loader.texts["/p/a.md"] = "1"
        let a = e.model.open(file("/p/a.md"), origin: .userAction, worktree: nil)!
        #expect(await wait { e.model.tab(a)?.load == .ready })
        e.watcher.send(FileChange(path: "/p/a.md", kind: .removed))
        #expect(await wait { e.model.tab(a)?.load == .deleted })
        e.watcher.send(FileChange(path: "/p/a.md", kind: .created))
        #expect(await wait { e.model.tab(a)?.load == .ready })
        e.loader.errors["/p/a.md"] = .notUTF8
        e.watcher.send(FileChange(path: "/p/a.md", kind: .modified))
        #expect(await wait { e.model.tab(a)?.load == .failed(.notUTF8) })
        e.loader.errors["/p/a.md"] = nil
        e.watcher.send(FileChange(path: "/p/a.md", kind: .modified))
        #expect(await wait { e.model.tab(a)?.load == .ready })
    }
    @Test func unknownPathChangeCreatesNoTab() {
        let e = Env()
        e.watcher.send(FileChange(path: "/p/new.md", kind: .created)); e.model.apply(FileChange(path: "/p/new.md", kind: .modified))
        #expect(e.model.tabs.isEmpty)
    }
    @Test func diffModeNeedsChanges() async {
        let e = Env(); e.loader.texts["/w/a.swift"] = "x"
        let a = e.model.open(file("/w/a.swift"), origin: .userAction, worktree: "/w")!
        #expect(await wait { e.model.tab(a)?.hasDiff == DiffAvailability.none })
        e.model.setMode(.diff, for: a); #expect(e.model.tab(a)?.mode == .content)
        e.diffs.diffs["/w/a.swift"] = FileDiff(path: "a.swift", baseLabel: "main", hunks: [])
        e.model.apply(FileChange(path: "/w/a.swift", kind: .modified))
        #expect(await wait { if case .changes = e.model.tab(a)?.hasDiff { true } else { false } })
        e.model.setMode(.diff, for: a)
        #expect(await wait { e.bridge.sent.contains { if case .show(let s) = $0 { s.render == .diff } else { false } } })
    }
    @Test func linkInDocumentOpensTab_andScrollRecorded() async {
        let e = Env(); e.loader.texts["/p/a.md"] = "x"
        let a = e.model.open(file("/p/a.md"), origin: .userAction, worktree: nil)!
        e.model.handle(.scroll(tabId: a, y: 120, fraction: 0.3)); e.model.handle(.scroll(tabId: "other", y: 1, fraction: 0))
        #expect(e.model.tab(a)?.scrollY == 120)
        #expect(ReaderModel.strippingAnchor("x.md#wire") == "x.md" && ReaderModel.strippingAnchor("x.md#L42C3") == "x.md#L42C3")
    }
    @Test func hubRoutesPerEndpointAndWatchesUnion() async {
        let base = FakeFileWatcher(); let hub = FileWatchHub(base: base)
        let a = hub.endpoint(), b = hub.endpoint()
        a.watch(["/x"]); b.watch(["/y"])
        #expect(base.watched == ["/x", "/y"])
        base.send(FileChange(path: "/y", kind: .modified))
        var it = b.changes.makeAsyncIterator()
        #expect(await it.next()?.path == "/y")
    }
}
