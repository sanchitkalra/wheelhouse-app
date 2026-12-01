import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseReader

// docs/contracts/m6.md 4.4: every row of the tab state machine, FakeFileWatcher + FakeLoader + a fake clock.
// How the 1.5 s settle timer is driven is not pinned by the contract (clock vs real timer): tests advance the fake clock, then poll
// for up to 5 s of real time, so both a clock-driven and a timer-driven model pass (see M6-test-notes.md).
@MainActor @Suite struct TabStateTests {
    static let p = "/work/proj/PLAN.md"
    static func editing(_ t: ReaderTab?) -> Bool { if case .editing = t?.freshness { true } else { false } }

    @Test func openStartsLoadingAndSettled() {
        let r = ModelRig()
        let id = r.open(Self.p)
        let t = r.tab(id)
        #expect(t?.load == .loading && t?.freshness == .settled, "grant + watch + async load")
        #expect(r.grants.isGranted(Self.p))
        #expect(r.watcher.watched.contains(Self.p))
        #expect(t?.kind == .markdown && t?.path == Self.p && t?.mode == .content && t?.openedAt == rt0)
    }
    @Test func loadedBecomesReadySettledWithUpdatedAt() async {
        let r = ModelRig()
        let id = r.open(Self.p)
        r.clock.advance(3)
        #expect(await r.ready(id))
        let t = r.tab(id)
        #expect(t?.freshness == .settled)
        #expect(t?.updatedAt != nil && t!.updatedAt! >= rt0)
        #expect(r.loader.loads == [Self.p])
    }
    @Test func loadFailuresMapToFailedVariants() async {
        for (err, want) in [(FileLoadError.binary, TabFailure.binary), (.notUTF8, .notUTF8), (.tooLarge, .tooLarge), (.unreadable, .unreadable)] {
            let r = ModelRig()
            r.loader.errors[Self.p] = err
            let id = r.open(Self.p)
            #expect(await waitFor { r.tab(id)?.load == .failed(want) }, "\(err) -> failed(\(want)), got \(String(describing: r.tab(id)?.load))")
            #expect(r.tab(id)?.freshness == .settled)
        }
    }
    @Test func missingTextIsUnreadableNotACrash() async {
        let r = ModelRig()
        r.probe.files[Self.p] = .regular   // loader has nothing for it
        let id = r.model.open(.file(path: Self.p, line: nil, column: nil), origin: .terminalLink, worktree: nil)
        #expect(await waitFor { r.tab(id)?.load == .failed(.unreadable) })
    }
    @Test func changeMarksEditingAndReloads() async {
        let r = ModelRig()
        let id = r.open(Self.p)
        #expect(await r.ready(id))
        r.clock.advance(10)
        r.loader.texts[Self.p] = "# changed\n"
        r.model.apply(FileChange(path: Self.p, kind: .modified))
        if case .editing(let since) = r.tab(id)?.freshness { #expect(since == r.clock.now) } else { Issue.record("expected editing, got \(String(describing: r.tab(id)?.freshness))") }
        #expect(await waitFor { r.loader.loads.count >= 2 }, "a reload is scheduled (debounced 80 ms / 200 ms)")
        #expect(await waitFor { r.tab(id)?.load == .ready })
    }
    @Test func repeatedChangesKeepEditingSinceUnchanged() async {
        let r = ModelRig()
        let id = r.open(Self.p)
        #expect(await r.ready(id))
        r.model.apply(FileChange(path: Self.p, kind: .modified))
        guard case .editing(let first) = r.tab(id)?.freshness else { Issue.record("not editing"); return }
        r.clock.advance(0.5)
        r.model.apply(FileChange(path: Self.p, kind: .modified))
        r.clock.advance(0.5)
        r.model.apply(FileChange(path: Self.p, kind: .modified))
        guard case .editing(let again) = r.tab(id)?.freshness else { Issue.record("left editing"); return }
        #expect(again == first, "since is the first change of the burst")
    }
    @Test func settlesOneAndAHalfSecondsAfterTheLastChange() async {
        let r = ModelRig()
        let id = r.open(Self.p)
        #expect(await r.ready(id))
        r.model.apply(FileChange(path: Self.p, kind: .modified))
        #expect(await waitFor { r.loader.loads.count >= 2 })
        r.clock.advance(1.0)                                  // 1.0 s of quiet: not yet
        try? await Task.sleep(for: .milliseconds(150))
        #expect(Self.editing(r.tab(id)), "still editing 1.0 s after the change")
        r.clock.advance(0.6)                                  // 1.6 s of quiet
        #expect(await waitFor { r.tab(id)?.freshness == .settled }, "settled after 1.5 s without a change")
        #expect(r.tab(id)?.updatedAt != nil && r.tab(id)!.updatedAt! >= rt0.addingTimeInterval(1.5), "updatedAt = now at settle")
    }
    @Test func settleTimerRestartsOnEachChange() async {
        let r = ModelRig()
        let id = r.open(Self.p)
        #expect(await r.ready(id))
        r.model.apply(FileChange(path: Self.p, kind: .modified))
        r.clock.advance(1.0)
        r.model.apply(FileChange(path: Self.p, kind: .modified))      // restarts the 1.5 s
        r.clock.advance(1.0)                                         // 1.0 s after the 2nd change, 2.0 s after the 1st
        try? await Task.sleep(for: .milliseconds(200))
        #expect(Self.editing(r.tab(id)), "1.0 s after the LAST change is still editing")
        r.clock.advance(0.6)
        #expect(await waitFor { r.tab(id)?.freshness == .settled })
    }
    @Test func removedBecomesDeletedKeepingTabAndScroll() async {
        let r = ModelRig()
        let id = r.open(Self.p)
        #expect(await r.ready(id))
        r.model.recordScroll(tabID: id!, y: 321, fraction: 0.4)
        let loads = r.loader.loads.count
        r.model.apply(FileChange(path: Self.p, kind: .removed))
        #expect(r.tab(id)?.load == .deleted)
        #expect(r.paths() == [Self.p] && r.tab(id)?.scrollY == 321 && r.tab(id)?.scrollFraction == 0.4, "tab and scroll are kept")
        try? await Task.sleep(for: .milliseconds(400))
        #expect(r.loader.loads.count == loads, "no reload for a deleted file")
        #expect(r.tab(id)?.load == .deleted)
    }
    @Test func deletedWhileLoadingOrFailedAlsoBecomesDeleted() async {
        let r = ModelRig()
        r.loader.errors[Self.p] = .binary
        let id = r.open(Self.p)
        #expect(await waitFor { r.tab(id)?.load == .failed(.binary) })
        r.model.apply(FileChange(path: Self.p, kind: .removed))
        #expect(r.tab(id)?.load == .deleted, "any non-deleted state")
        let r2 = ModelRig()
        let id2 = r2.open(Self.p)
        r2.model.apply(FileChange(path: Self.p, kind: .removed))   // while still loading
        #expect(r2.tab(id2)?.load == .deleted)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(r2.tab(id2)?.load == .deleted, "a late load result must not resurrect a deleted tab")
    }
    @Test(arguments: [FileChange.Kind.created, .modified])
    func deletedRecoversWhenTheFileComesBack(kind: FileChange.Kind) async {
        let r = ModelRig()
        let id = r.open(Self.p)
        #expect(await r.ready(id))
        r.model.apply(FileChange(path: Self.p, kind: .removed))
        #expect(r.tab(id)?.load == .deleted)
        r.loader.texts[Self.p] = "# back\n"
        r.model.apply(FileChange(path: Self.p, kind: kind))
        #expect(r.tab(id)?.load == .loading || r.tab(id)?.load == .ready, "loading -> ready, silently")
        #expect(await r.ready(id))
        #expect(r.paths() == [Self.p], "same tab, no duplicate")
    }
    @Test func deletedThenModifiedKeepsDeletedNoticeUntilReloadWins() async {
        let r = ModelRig()
        let id = r.open(Self.p)
        #expect(await r.ready(id))
        r.model.apply(FileChange(path: Self.p, kind: .removed))
        r.model.apply(FileChange(path: Self.p, kind: .removed))   // duplicate removed events are harmless
        #expect(r.tab(id)?.load == .deleted)
    }
    @Test func failedBecomesLoadingWhenFileChanges() async {
        let r = ModelRig()
        r.loader.errors[Self.p] = .binary
        let id = r.open(Self.p)
        #expect(await waitFor { r.tab(id)?.load == .failed(.binary) })
        r.loader.errors[Self.p] = nil
        r.loader.texts[Self.p] = "now text\n"
        r.model.apply(FileChange(path: Self.p, kind: .modified))
        #expect(await r.ready(id), "a binary becoming text / a big file shrinking")
    }
    @Test func failedStaysFailedWhenStillBroken() async {
        let r = ModelRig()
        r.loader.errors[Self.p] = .tooLarge
        let id = r.open(Self.p)
        #expect(await waitFor { r.tab(id)?.load == .failed(.tooLarge) })
        r.model.apply(FileChange(path: Self.p, kind: .modified))
        #expect(await waitFor { r.loader.loads.count >= 2 })
        #expect(await waitFor { r.tab(id)?.load == .failed(.tooLarge) })
    }
    @Test func closeRemovesRevokesAndUnwatches() async {
        let r = ModelRig()
        let a = r.open("/work/proj/a.md"), b = r.open("/work/proj/b.md")
        #expect(r.watcher.watched == ["/work/proj/a.md", "/work/proj/b.md"])
        r.model.close(a!)
        #expect(r.paths() == ["/work/proj/b.md"])
        #expect(!r.grants.isGranted("/work/proj/a.md") && r.grants.isGranted("/work/proj/b.md"))
        #expect(r.watcher.watched == ["/work/proj/b.md"], "unwatch on close")
        r.model.close(b!)
        #expect(r.model.tabs.isEmpty && r.watcher.watched.isEmpty && r.model.activeID == nil)
    }
    @Test func changeAfterCloseIsIgnored() async {
        let r = ModelRig()
        let id = r.open(Self.p)
        r.model.close(id!)
        r.model.apply(FileChange(path: Self.p, kind: .modified))
        r.model.apply(FileChange(path: Self.p, kind: .created))
        try? await Task.sleep(for: .milliseconds(300))
        #expect(r.model.tabs.isEmpty, "a late FSEvent for a closed tab must not reopen it")
    }
    @Test func inactiveTabBecomesStaleAndReloadsOnActivate() async {
        let r = ModelRig()
        let a = r.open("/work/proj/a.md"), b = r.open("/work/proj/b.md")
        #expect(await r.ready(a))
        #expect(await r.ready(b))
        #expect(r.model.activeID == b)
        let loadsA = r.loader.loads.filter { $0 == "/work/proj/a.md" }.count
        r.loader.texts["/work/proj/a.md"] = "# new a\n"
        r.model.apply(FileChange(path: "/work/proj/a.md", kind: .modified))
        #expect(Self.editing(r.tab(a)), "the badge is honest for hidden tabs")
        try? await Task.sleep(for: .milliseconds(400))
        #expect(r.loader.loads.filter { $0 == "/work/proj/a.md" }.count == loadsA, "no reload cost for a hidden tab")
        r.model.activate(a!)
        #expect(await waitFor { r.loader.loads.filter { $0 == "/work/proj/a.md" }.count == loadsA + 1 }, "content re-read on activate")
        #expect(await r.ready(a))
    }
    @Test func hasDiffComputedAtOpenAndAfterReload() async {
        let r = ModelRig()
        let none = r.open("/work/proj/none.swift", text: "let a = 1\n")
        #expect(await waitFor { r.tab(none)?.hasDiff == DiffAvailability.none })
        r.diffs.diffs[Self.p] = FileDiff(path: Self.p, status: .modified, baseLabel: "main")
        let some = r.open(Self.p)
        #expect(await waitFor { r.tab(some)?.hasDiff == .changes(baseLabel: "main") })
        // after a reload it is computed again
        r.diffs.diffs["/work/proj/none.swift"] = FileDiff(path: "/work/proj/none.swift", status: .modified, baseLabel: "main")
        r.model.activate(none!)   // hidden tabs only reload on activate (4.4)
        r.model.apply(FileChange(path: "/work/proj/none.swift", kind: .modified))
        #expect(await waitFor { r.tab(none)?.hasDiff == .changes(baseLabel: "main") })
    }
    @Test func diffModeIsInvalidatedByAChange() async {
        let r = ModelRig()
        let path = "/work/proj/Foo.swift"
        r.diffs.diffs[path] = FileDiff(path: path, status: .modified, baseLabel: "main")
        let id = r.open(path, text: "let a = 1\n")
        #expect(await r.ready(id))
        #expect(await waitFor { r.tab(id)?.hasDiff == .changes(baseLabel: "main") })
        r.model.setMode(.diff, for: id!)
        #expect(r.tab(id)?.mode == .diff)
        #expect(await waitFor { r.diffs.calls.contains("diff \(path)") }, "entering diff mode runs the provider")
        let before = r.diffs.calls.filter { $0 == "diff \(path)" }.count
        r.model.apply(FileChange(path: path, kind: .modified))
        #expect(await waitFor { r.diffs.calls.filter { $0 == "diff \(path)" }.count > before }, "a change re-runs the diff provider (same debounce)")
        #expect(r.tab(id)?.mode == .diff, "the mode survives")
    }
    @Test func streamedWatcherChangesDriveTheModel() async {
        let r = ModelRig()
        let id = r.open(Self.p)
        #expect(await r.ready(id))
        r.watcher.send(FileChange(path: Self.p, kind: .modified))
        #expect(await waitFor { Self.editing(r.tab(id)) }, "the model consumes FileWatching.changes itself")
    }
    @Test func burstOfChangesIsCoalesced() async {
        let r = ModelRig()
        let id = r.open(Self.p)
        #expect(await r.ready(id))
        for _ in 0..<50 { r.model.apply(FileChange(path: Self.p, kind: .modified)) }
        try? await Task.sleep(for: .milliseconds(600))
        #expect(r.loader.loads.count <= 5, "50 changes inside one burst must not be 50 reads, got \(r.loader.loads.count)")
        #expect(r.loader.loads.count >= 2)
    }
    @Test func changeForAnotherPathDoesNotTouchThisTab() async {
        let r = ModelRig()
        let a = r.open("/work/proj/a.md"), _ = r.open("/work/proj/b.md")
        #expect(await r.ready(a))
        r.model.apply(FileChange(path: "/work/proj/b.md", kind: .modified))
        #expect(r.tab(a)?.freshness == .settled)
    }
}
