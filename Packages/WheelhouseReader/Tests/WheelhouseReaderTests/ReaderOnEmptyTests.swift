import Testing
@testable import WheelhouseReader

// User report 2026-11-26: closing the last reader tab must close the pane (the shell hooks `onEmpty`).
@MainActor @Suite struct ReaderOnEmptyTests {
    @Test func firesOnlyWhenTheLastTabCloses() throws {
        let r = ModelRig()
        var fired = 0
        r.model.onEmpty = { fired += 1 }
        let a = try #require(r.open("/work/proj/a.md")), b = try #require(r.open("/work/proj/b.md"))
        r.model.close(a); #expect(fired == 0, "one tab left")
        r.model.close(b); #expect(fired == 1 && r.model.tabs.isEmpty)
    }
    @Test func closingOnlyTabFires() throws {
        let r = ModelRig()
        var fired = 0
        r.model.onEmpty = { fired += 1 }
        let a = try #require(r.open("/work/proj/a.md"))
        r.model.close(a); #expect(fired == 1)
    }
}
