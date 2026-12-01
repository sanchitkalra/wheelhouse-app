import Testing
import Foundation
import WheelhouseCore
import WheelhouseAgents
@testable import WheelhouseShell

/// docs/contracts/m4b.md: archive any project, Archive view, session removal / clear empty, picker bypass, "Resume last" visibility.
@MainActor
struct M4bShellModelTests {
    func emptySession(_ e: ShellEnv, _ id: String, project: String = "p1", ended: Bool = true) throws {
        try e.store.insert(Session(id: id, projectId: project, title: "Claude Code 1", cwd: "/x", startedAt: e.t0 + 40, endedAt: ended ? e.t0 + 50 : nil))
        try e.store.recordEvent(sessionId: id, kind: "sessionStarted", payloadJSON: nil, at: e.t0 + 40)
    }

    // MARK: archiveProject
    @Test func archivingANonSelectedProjectLeavesSelectionAlone() throws {
        let e = try ShellEnv()
        e.model.archiveProject(id: "p3")
        #expect(try e.project("p3").status == .archived && e.model.selectedProjectID == "p1" && e.model.shownProject?.project.id == "p1")
        #expect(!e.model.snapshot.groups.flatMap(\.live).contains { $0.id == "p3" })
    }

    @Test func archivingNonSelectedWithOpenSessionsConfirmsThatProjectNotTheShownOne() throws {
        let e = try ShellEnv()
        let id = try #require(e.manager.newSession(projectId: "p3", agent: .other))
        try e.store.recordEvent(sessionId: id, kind: "working", payloadJSON: nil, at: e.t0 + 500)
        e.model.archiveProject(id: "p3")
        #expect(e.model.archiveConfirm == ArchiveConfirm(projectID: "p3", name: "Three", openCount: 1))
        #expect(try e.project("p3").status == .live)
        e.model.archiveShownProject(confirmed: true)     // confirms what was asked about (p3), not the shown p1
        #expect(try e.project("p3").status == .archived && e.project("p1").status == .live)
        #expect(e.model.selectedProjectID == "p1" && e.backend.released.contains(id) && e.model.archiveConfirm == nil)
    }

    @Test func archivingTheSelectedProjectMovesToNeighbour() throws {
        let e = try ShellEnv()
        e.model.archiveProject(id: "p1")
        #expect(e.model.selectedProjectID == "p2")
        e.model.archiveSelectedProject()                  // the Go menu / ⌃⌘A path
        #expect(try e.project("p2").status == .archived && e.model.selectedProjectID == "p3")
    }

    @Test func archivingUnknownOrAlreadyArchivedIsANoOp() throws {
        let e = try ShellEnv()
        e.model.archiveProject(id: "nope")
        try e.store.archiveProject(id: "p2", now: e.t0 + 1); e.model.refresh()
        e.model.archiveProject(id: "p2")
        #expect(e.model.selectedProjectID == "p1" && e.model.archiveConfirm == nil && e.model.snapshot.liveCount == 2)
    }

    // MARK: Archive view
    @Test func archiveViewOpensAndClosesWithoutTouchingSelection() throws {
        let e = try ShellEnv()
        #expect(!e.model.archiveViewOpen)
        e.model.closeArchiveView(); #expect(!e.model.archiveViewOpen)
        e.model.openArchiveView()
        #expect(e.model.archiveViewOpen && e.model.selectedProjectID == "p1")
        e.model.closeArchiveView()
        #expect(!e.model.archiveViewOpen && e.model.selectedProjectID == "p1")
    }

    @Test func archivedRowsSearchAndCounts() throws {
        let e = try ShellEnv()
        try e.addSession("a", project: "p2", start: e.t0, end: e.t0 + 5); try e.addSession("b", project: "p2", start: e.t0 + 6, end: e.t0 + 9)
        try e.store.archiveProject(id: "p2", now: e.t0 + 1); try e.store.archiveProject(id: "p3", now: e.t0 + 1)
        #expect(e.model.archivedRows(search: "").map(\.id) == ["p2", "p3"])          // newest activity first
        let two = try #require(e.model.archivedRows(search: "  TWO ").first)
        #expect(two.id == "p2" && two.sessionCount == 2 && two.repoName == "pay" && two.branch == "b2")
        #expect(e.model.archivedRows(search: "web").map(\.id) == ["p3"])             // repo name
        #expect(e.model.archivedRows(search: "b3").map(\.id) == ["p3"])              // branch
        #expect(e.model.archivedRows(search: "zzz").isEmpty)
    }

    @Test func resumeArchivedClosesViewAndSelectsTheLiveProject() async throws {
        let e = try ShellEnv()
        try e.store.archiveProject(id: "p3", now: e.t0 + 1); e.model.refresh()
        e.model.openArchiveView()
        await e.model.resumeArchived(id: "p3")
        #expect(!e.model.archiveViewOpen)
        #expect(try e.project("p3").status == .live)
        #expect(e.model.selectedProjectID == "p3" && e.model.viewedArchivedID == nil)
    }

    @Test func archiveGroupingGroupsByRepoAndScopedRepoFirst() {
        func r(_ id: String, _ repo: String, _ rn: String) -> ArchivedRow { ArchivedRow(id: id, repoId: repo, repoName: rn, name: id, branch: nil, lastActiveAt: 1, sessionCount: 0) }
        let rows = [r("1", "rb", "beta"), r("2", "ra", "Alpha"), r("3", "rb", "beta"), r("4", "rc", "gamma")]
        let g = ArchiveGrouping.groups(rows, scopeRepoID: nil)
        #expect(g.map(\.name) == ["Alpha", "beta", "gamma"] && g[1].rows.map(\.id) == ["1", "3"])
        #expect(ArchiveGrouping.groups(rows, scopeRepoID: "rc").map(\.id) == ["rc", "ra", "rb"])
        #expect(ArchiveGrouping.groups([], scopeRepoID: nil).isEmpty)
    }

    @Test func archiveEmptyStateCopyIsExact() {
        #expect(ArchiveGrouping.emptyCopy(query: "") == "No archived projects")
        #expect(ArchiveGrouping.emptyCopy(query: "   ") == "No archived projects")
        #expect(ArchiveGrouping.emptyCopy(query: " abc ") == "No matches for “abc”")
    }

    @Test func archiveHighlightMovesAndClamps() {
        func r(_ id: String) -> ArchivedRow { ArchivedRow(id: id, repoId: "r", repoName: "r", name: id, branch: nil, lastActiveAt: 1, sessionCount: 0) }
        let flat = [r("a"), r("b"), r("c")]
        #expect(ArchiveGrouping.moved(nil, by: 1, in: flat) == "a")
        #expect(ArchiveGrouping.moved(nil, by: -1, in: flat) == "c")
        #expect(ArchiveGrouping.moved("b", by: 1, in: flat) == "c" && ArchiveGrouping.moved("c", by: 1, in: flat) == "c")
        #expect(ArchiveGrouping.moved("a", by: -1, in: flat) == "a")
        #expect(ArchiveGrouping.moved("a", by: 1, in: []) == nil)
    }

    // MARK: remove / clear empty
    @Test func removeSessionDeletesRowHistoryAndTabAndKeepsTodos() throws {
        let e = try ShellEnv()
        e.model.addTodo(text: "keep", linkToShown: true)
        e.model.startSession(agent: .other)
        let id = try #require(e.backend.started.first)
        #expect(e.model.center.tabs.contains(.session(id)))
        try e.store.recordEvent(sessionId: id, kind: "working", payloadJSON: nil, at: e.t0 + 600)
        e.model.removeSession(id)
        #expect(try e.store.session(id: id) == nil && e.backend.released == [id])
        #expect(!e.model.center.tabs.contains(.session(id)) && e.model.manager?.sessions[id] == nil)
        #expect(e.model.overview?.sessionCount == 0 && e.model.overview?.todos.count == 1)
    }

    @Test func removeEndedSessionUpdatesOverview() throws {
        let e = try ShellEnv()
        try e.addSession("old", start: e.t0 + 1, end: e.t0 + 2); try e.addSession("new", start: e.t0 + 10, end: e.t0 + 20)
        e.model.refresh()
        #expect(e.model.overview?.sessionCount == 2)
        e.model.removeSession("old")
        #expect(e.model.overview?.sessionCount == 1 && e.model.overview?.days.flatMap(\.sessions).map(\.id) == ["new"])
        e.model.removeSession("old")   // gone already: no crash
    }

    @Test func clearEmptySessionsCountsAndClearsShownProjectOnly() throws {
        let e = try ShellEnv()
        try emptySession(e, "e1"); try emptySession(e, "e2")
        try emptySession(e, "other", project: "p2")
        try emptySession(e, "openEmpty", ended: false)
        try e.addSession("real", start: e.t0 + 60, end: e.t0 + 70)
        e.model.refresh()
        #expect(e.model.emptySessionCount() == 2)                  // ended + empty in the shown project only
        e.model.clearEmptySessions()
        #expect(e.model.emptySessionCount() == 0)
        for id in ["e1", "e2"] { #expect(try e.store.session(id: id) == nil) }
        for id in ["other", "openEmpty", "real"] { #expect(try e.store.session(id: id) != nil, "\(id) must stay") }
        #expect(e.model.overview?.sessionCount == 2)   // openEmpty + real; "other" lives in p2
    }

    @Test func clearEmptyWithNothingToClearChangesNothing() throws {
        let e = try ShellEnv()
        try e.addSession("real", start: e.t0 + 60, end: e.t0 + 70); e.model.refresh()
        #expect(e.model.emptySessionCount() == 0)
        e.model.clearEmptySessions()
        #expect(e.model.overview?.sessionCount == 1)
    }

    // MARK: picker ⌘↩ bypass (model level: only for agents that support it)
    @Test func pickerRowsAdvertiseBypassSupportPerAgent() throws {
        let e = try ShellEnv()
        e.model.installedAgents = [.claude: "/bin/claude", .codex: "/bin/codex", .pi: "/bin/pi"]
        let rows = e.model.pickerAgents.filter { [.claude, .codex, .pi].contains($0.id) }
        #expect(rows.map(\.id) == [.claude, .codex, .pi] && rows.map(\.supportsBypass) == [true, true, false])
        #expect(rows[2].bypassNote.isEmpty && !rows[0].bypassNote.isEmpty && !rows[1].bypassNote.isEmpty)
    }

    @Test func chooseAgentBypassStartsInBypassForCodexButPiIsRefused() throws {
        let e = try ShellEnv()
        e.model.installedAgents = [.claude: "/bin/claude", .codex: "/bin/codex", .pi: "/bin/pi"]
        e.model.agentPickerOpen = true
        e.model.chooseAgent(.pi, bypass: true)
        #expect(e.backend.started.isEmpty && e.model.agentPickerOpen && e.manager.bypass.isEmpty)
        e.model.chooseAgent(.pi, bypass: false)
        #expect(e.backend.started.count == 1 && !e.model.agentPickerOpen && e.manager.bypass.isEmpty)
        e.model.agentPickerOpen = true
        e.model.chooseAgent(.codex, bypass: true)
        #expect(e.backend.started.count == 2 && !e.model.agentPickerOpen && e.manager.bypass.count == 1)
    }

    @Test func chooseAgentBypassForUninstalledAgentIsRefused() throws {
        let e = try ShellEnv()
        e.model.installedAgents = [.pi: "/bin/pi"]
        e.model.chooseAgent(.claude, bypass: true)
        #expect(e.backend.started.isEmpty)
    }

    // MARK: Resume last
    @Test func resumeLastTargetIsNilWhenThereIsNothingToResume() throws {
        let e = try ShellEnv()
        #expect(e.model.overview?.resumeTargetId == nil)             // no sessions at all: the header hides "Resume last"
        try e.addSession("old", start: e.t0 + 1, end: e.t0 + 2); e.model.refresh()
        #expect(e.model.overview?.resumeTargetId == "old")
        e.model.removeSession("old")
        #expect(e.model.overview?.resumeTargetId == nil)             // removing the last one hides it again
    }

    @Test func closingAnEmptySessionLeavesNothingToResume() throws {
        let e = try ShellEnv()
        let id = try #require(e.manager.newSession(projectId: "p1", agent: .other))
        try e.store.recordEvent(sessionId: id, kind: "sessionStarted", payloadJSON: nil, at: e.t0 + 500)
        e.manager.close(sessionId: id); e.model.refresh()
        #expect(e.model.overview?.resumeTargetId == nil && e.model.overview?.sessionCount == 0)
    }
}
