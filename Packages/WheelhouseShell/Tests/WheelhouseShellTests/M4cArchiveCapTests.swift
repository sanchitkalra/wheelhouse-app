import Testing
import WheelhouseCore
@testable import WheelhouseShell

/// M4c C2(c): the pure parts of the 25-row cap. Expansion state (`expanded`) is view @State in ArchiveView and is not reachable from tests.
struct M4cArchiveCapTests {
    func rows(_ n: Int, repo: String = "r") -> [ArchivedRow] {
        (0..<n).map { ArchivedRow(id: "\(repo)\($0)", repoId: repo, repoName: repo, name: "n\($0)", branch: nil, lastActiveAt: 1_000 - $0, sessionCount: 0) }
    }
    @Test func capIs25() { #expect(ArchiveView.cap == 25) }

    @Test func groupingKeepsEveryRowSoShowMoreCountIsTotalMinusCap() {
        let g = ArchiveGrouping.groups(rows(30) + rows(3, repo: "q"), scopeRepoID: nil)
        #expect(g.map(\.rows.count) == [3, 30])
        #expect(g[1].rows.count - ArchiveView.cap == 5)           // "Show more (5)"
        #expect(g[0].rows.count <= ArchiveView.cap)               // small group: no button
    }
    @Test func highlightMovesThroughHiddenRowsInStoreOrder() {
        let flat = rows(30)
        #expect(ArchiveGrouping.moved("r24", by: 1, in: flat) == "r25")     // first hidden row is reachable (the view then expands its group)
        #expect(ArchiveGrouping.moved("r29", by: 1, in: flat) == "r29")
        #expect(ArchiveGrouping.moved(nil, by: -1, in: flat) == "r29")
    }
}
