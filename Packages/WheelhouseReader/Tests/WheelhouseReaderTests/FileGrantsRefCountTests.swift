import Testing
import Foundation
@testable import WheelhouseReader

// docs/contracts/m6.md 3.3: grants are reference-counted per canonical path.
@MainActor @Suite struct FileGrantsRefCountTests {
    private func second(_ r: ModelRig) -> ReaderModel {
        ReaderModel(grants: r.grants, probe: r.probe, loader: r.loader, watcher: FakeFileWatcher(), diffs: r.diffs, urls: r.urls,
                    clock: { [clock = r.clock] in clock.now }, log: r.sink.log)
    }
    @Test func twoModelsShareOneGrant() {
        let r = ModelRig(), m2 = second(r)
        let a = r.open("/work/a.md")!
        let b = m2.open(.file(path: "/work/a.md", line: nil, column: nil), origin: .userAction, worktree: nil)!
        let t1 = r.model.token(for: a)!, t2 = m2.token(for: b)!
        r.model.close(a)
        #expect(r.grants.path(for: t2) == "/work/a.md" && r.grants.isGranted("/work/a.md"), "other model's token survives")
        m2.close(b)
        #expect(!r.grants.isGranted("/work/a.md") && r.grants.path(for: t1) == nil && r.grants.path(for: t2) == nil)
    }
    @Test func doubleOpenAndModeSwitchDoNotLeak() {
        let r = ModelRig()
        let id = r.open("/work/a.md")!
        #expect(r.open("/work/a.md") == id, "same tab")
        r.model.setMode(.source, for: id)
        r.model.close(id)
        #expect(!r.grants.isGranted("/work/a.md"), "one close fully revokes")
    }
    @Test func clearRevokesEachOnce() {
        let r = ModelRig(), m2 = second(r)
        r.open("/work/a.md"); r.open("/work/b.md")
        m2.open(.file(path: "/work/a.md", line: nil, column: nil), origin: .userAction, worktree: nil)
        r.model.clear(project: "p")
        #expect(r.grants.isGranted("/work/a.md") && !r.grants.isGranted("/work/b.md"))
    }
    @Test func revokeUnderflowIsIgnored() {
        let g = FileGrants()
        g.revoke(canonicalPath: "/x")
        let t = g.grant(canonicalPath: "/x")
        #expect(g.path(for: t) == "/x")
        g.revoke(canonicalPath: "/x"); g.revoke(canonicalPath: "/x")
        #expect(!g.isGranted("/x"))
    }
}
