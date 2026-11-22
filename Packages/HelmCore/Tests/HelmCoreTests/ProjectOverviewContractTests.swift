import Foundation
import Testing
@testable import HelmCore

// docs/contracts/m4.md section 3 (projectOverview, clustering, resume target).
private let base = 1_704_067_200   // 2024-01-01T00:00:00Z

@Suite struct ProjectOverviewContractTests {
    private func ov(_ s: HelmStore, _ id: String = "p1", now: Int = base + 10 * 86_400, cal: Calendar = utcCalendar()) throws -> ProjectOverview {
        try #require(try s.projectOverview(id: id, now: now, calendar: cal))
    }
    private func ids(_ o: ProjectOverview) -> [[[String]]] { o.days.map { $0.clusters.map { $0.map(\.id) } } }

    @Test func overviewUnknownProjectIsNil() throws {
        #expect(try baseStore().projectOverview(id: "nope", now: base, calendar: utcCalendar()) == nil)
    }

    @Test func overviewIncludesClosedSessionsAndCountsTopLevelOnly() throws {
        let s = try baseStore()
        try addSession(s, "open", start: base + 3_000, last: base + 3_100)
        try addSession(s, "c1", start: base, end: base + 60)
        try addSession(s, "c2", start: base + 1_000, end: base + 1_060)
        try addSession(s, "sub1", start: base + 10, end: base + 20, parent: "c1")
        try addSession(s, "sub2", start: base + 3_010, parent: "open")
        let o = try ov(s)
        #expect(o.sessionCount == 3)
        #expect(o.project.id == "p1" && o.repo.id == "r1" && o.lastActiveAt == T0)
        let all = o.days.flatMap(\.clusters).flatMap { $0 }.map(\.id)
        #expect(Set(all) == ["open", "c1", "c2"])
    }

    @Test func overviewExcludesSubagentSessions() throws {
        let s = try baseStore()
        try addSession(s, "top", start: base, end: base + 100)
        try addSession(s, "sub", start: base + 10, end: base + 50, parent: "top")      // overlaps but must not appear or form a cluster member
        let o = try ov(s)
        #expect(ids(o) == [[["top"]]])
    }

    @Test func overviewGroupsByLocalDayNewestFirst() throws {
        let s = try baseStore()
        try addSession(s, "a", start: base + 23 * 3600, end: base + 23 * 3600 + 60)        // Jan 1 23:00Z = Jan 2 04:30 IST
        try addSession(s, "b", start: base + 25 * 3600, end: base + 25 * 3600 + 60)        // Jan 2 01:00Z = Jan 2 06:30 IST
        let utc = try ov(s, cal: utcCalendar())
        #expect(ids(utc) == [[["b"]], [["a"]]])
        #expect(utc.days.map(\.dayStart) == [base + 86_400, base])
        #expect(utc.days.map(\.id) == utc.days.map(\.dayStart))
        let ist = try ov(s, cal: istCalendar())
        #expect(ids(ist) == [[["b"], ["a"]]])                                              // one local day, newest cluster first
        #expect(ist.days.map(\.dayStart) == [base + 86_400 - 19_800])
    }

    @Test func overviewClustersOverlappingSessionsAsParallel() throws {
        let s = try baseStore(); let o0 = base + 36_000
        try addSession(s, "s1", start: o0, end: o0 + 1_000)
        try addSession(s, "s2", start: o0 + 500, end: o0 + 700)                // inside s1
        try addSession(s, "s3", start: o0 + 1_000, end: o0 + 1_100)            // starts exactly when cluster ends: NOT joined
        try addSession(s, "s4", start: o0 + 5_000, end: o0 + 5_100)
        #expect(ids(try ov(s)) == [[["s4"], ["s3"], ["s1", "s2"]]])
    }

    @Test func overviewClusterEndExtendsWithMembers() throws {
        let s = try baseStore(); let o0 = base + 36_000
        try addSession(s, "s1", start: o0, end: o0 + 1_000)
        try addSession(s, "s2", start: o0 + 900, end: o0 + 2_000)
        try addSession(s, "s3", start: o0 + 1_500, end: o0 + 1_600)            // only overlaps s2, which extended the cluster
        #expect(ids(try ov(s)) == [[["s1", "s2", "s3"]]])
    }

    @Test func overviewClusterSortsMembersByStartAscRegardlessOfInsertOrder() throws {
        let s = try baseStore(); let o0 = base + 36_000
        try addSession(s, "late", start: o0 + 200, end: o0 + 400)
        try addSession(s, "early", start: o0, end: o0 + 300)
        #expect(ids(try ov(s)) == [[["early", "late"]]])
    }

    @Test func overviewOpenSessionOverlapsUntilNow() throws {
        let s = try baseStore(); let o0 = base + 36_000
        try addSession(s, "open", start: o0)                                    // never ended: ends at now
        try addSession(s, "later", start: o0 + 5_000, end: o0 + 5_100)
        #expect(ids(try ov(s, now: o0 + 10_000)) == [[["open", "later"]]])
        // control: same shape but closed early => two clusters
        let s2 = try baseStore()
        try addSession(s2, "open", start: o0, end: o0 + 100)
        try addSession(s2, "later", start: o0 + 5_000, end: o0 + 5_100)
        #expect(ids(try ov(s2, now: o0 + 10_000)) == [[["later"], ["open"]]])
    }

    @Test func overviewResumeTargetPrefersOpenThenLastClosed() throws {
        let s = try baseStore()
        #expect(try ov(s).resumeTargetId == nil)
        try addSession(s, "c-a", start: base, end: base + 900)
        try addSession(s, "c-b", start: base + 10, end: base + 900)            // same end: id desc wins
        try addSession(s, "c-old", start: base + 20, end: base + 800)
        #expect(try ov(s).resumeTargetId == "c-b")
        try addSession(s, "o1", start: base + 100, last: base + 500)
        try addSession(s, "o2", start: base + 300)                              // lastEvent nil => startedAt 300 < 500
        #expect(try ov(s).resumeTargetId == "o1")
        try s.recordEvent(sessionId: "o2", kind: "x", payloadJSON: nil, at: base + 700)
        try s.setSessionState(id: "o2", state: .working, reason: nil, at: base + 700)
        #expect(try ov(s).resumeTargetId == "o2")
    }

    @Test func overviewResumeTargetIgnoresSubagents() throws {
        let s = try baseStore()
        try addSession(s, "top", start: base, end: base + 100)
        try addSession(s, "sub", start: base + 10, end: base + 900, parent: "top")
        #expect(try ov(s).resumeTargetId == "top")
    }

    @Test func overviewForArchivedProject() throws {
        let s = try baseStore()
        try addSession(s, "c", start: base, end: base + 60)
        try s.archiveProject(id: "p1", now: base + 500)
        let o = try ov(s)
        #expect(o.project.status == .archived && o.sessionCount == 1 && o.resumeTargetId == "c")
    }

    @Test func overviewTodosOpenFirstThenDone() throws {
        let s = try baseStore(); try addProjectRow(s, "p2")
        for i in 0..<3 { try s.insert(Todo(id: "open\(i)", projectId: "p1", text: "o", createdAt: T0 + i)) }
        for i in 0..<25 { try s.insert(Todo(id: "done\(i)", projectId: "p1", text: "d", createdAt: T0, doneAt: T0 + 100 + i)) }
        try s.insert(Todo(id: "foreign", projectId: "p2", text: "x", createdAt: T0 + 50))
        try s.insert(Todo(id: "unlinked", repoId: "r1", text: "x", createdAt: T0 + 60))
        let t = try ov(s).todos.map(\.id)
        #expect(t.count == 23)
        #expect(Array(t.prefix(3)) == ["open2", "open1", "open0"])
        #expect(Array(t.dropFirst(3)) == (0..<20).map { "done\(24 - $0)" })              // done_at desc, max 20
    }

    @Test func overviewCapsAt200NewestSessions() throws {
        let s = try baseStore()
        try s.db.write { db in
            for i in 0..<205 {
                try Session(id: "s\(i)", projectId: "p1", title: "s", cwd: "/", startedAt: base + i * 1_000, endedAt: base + i * 1_000 + 10).insert(db)
            }
        }
        let o = try ov(s, now: base + 400_000)
        #expect(o.sessionCount == 205)
        let shown = Set(o.days.flatMap(\.clusters).flatMap { $0 }.map(\.id))
        #expect(shown.count == 200 && shown.contains("s204") && !shown.contains("s0") && !shown.contains("s4") && shown.contains("s5"))
    }
}
