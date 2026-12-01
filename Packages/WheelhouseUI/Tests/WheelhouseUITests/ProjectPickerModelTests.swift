import Testing
@testable import WheelhouseUI

@MainActor
struct ProjectPickerModelTests {
    let groups = [
        ProjectPickerGroup(id: "r1", name: "pay", projects: [TodoProjectChoice(id: "p1", name: "Retry flow"), TodoProjectChoice(id: "p2", name: "Ledger")]),
        ProjectPickerGroup(id: "r2", name: "web", projects: []),
    ]

    @Test func rootListsNoProjectReposAndNew() {
        let m = ProjectPickerModel(groups: groups)
        #expect(m.rows.map(\.id) == ["none", "repo:r1", "repo:r2", "new:"])
        #expect(ProjectPickerModel(groups: groups, allowsNoProject: false).rows.first?.id == "repo:r1")
    }
    @Test func enterRepoThenPickAndBack() {
        let m = ProjectPickerModel(groups: groups)
        m.move(1)                                           // pay
        #expect(m.activateHighlighted() == nil && m.repoID == "r1")
        #expect(m.rows.map(\.id) == ["project:p1", "project:p2", "new:r1"])
        m.move(1); #expect(m.activateHighlighted() == .project("p2"))
        m.highlighted = 2; #expect(m.activateHighlighted() == .newProject(repoID: "r1"))
        #expect(m.back() && m.repoID == nil && !m.back())   // nothing left to undo at the top: caller closes
    }
    @Test func arrowRightEntersOnlyRepos() {
        let m = ProjectPickerModel(groups: groups)
        #expect(!m.enterHighlighted())                      // "No project"
        m.move(1); #expect(m.enterHighlighted() && m.inRepo)
    }
    @Test func searchMatchesRepoOrProjectAndClamps() {
        let m = ProjectPickerModel(groups: groups)
        m.query = "ledger"; #expect(m.rows.map(\.id) == ["repo:r1", "new:"])
        m.move(9); #expect(m.highlighted == 1); m.move(-9); #expect(m.highlighted == 0)
        #expect(m.back() && m.query.isEmpty)
        m.move(0); #expect(m.activate(.noProject) == .project(nil))
    }

    // MARK: M4c C1 additions (two-level navigation, entries, results)
    @Test func rowTitlesAndNewProjectEntries() {
        let m = ProjectPickerModel(groups: groups)
        #expect(m.rows.last == .newProject(repoID: nil, title: "New project…"))
        m.move(1); m.enterHighlighted()
        #expect(m.rows.last == .newProject(repoID: "r1", title: "New project in pay"))
        #expect(m.rows.first == .project(id: "p1", name: "Retry flow"))
        #expect(!m.rows.contains(.noProject))                                // no "No project" inside a repo
    }
    @Test func runPickerHasNoNoProjectEntryEvenWhenSearching() {
        let m = ProjectPickerModel(groups: groups, allowsNoProject: false)
        #expect(!m.rows.contains(.noProject))
        m.query = "no"; #expect(!m.rows.contains(.noProject))
        #expect(m.rows.contains(.newProject(repoID: nil, title: "New project…")))
    }
    @Test func selectionResultValues() {
        let m = ProjectPickerModel(groups: groups)
        #expect(m.activateHighlighted() == .project(nil))                    // No project
        m.highlighted = m.rows.count - 1
        #expect(m.activateHighlighted() == .newProject(repoID: nil))
        #expect(m.click(0) == .project(nil) && m.highlighted == 0)
        #expect(m.click(1) == nil && m.repoID == "r1")                       // repo click navigates, no result
        #expect(m.click(0) == .project("p1"))
        #expect(m.click(2) == .newProject(repoID: "r1"))
    }
    @Test func enteringARepoResetsQueryAndHighlight() {
        let m = ProjectPickerModel(groups: groups)
        m.query = "pay"; m.move(0)
        #expect(m.rows.map(\.id) == ["repo:r1", "new:"])
        m.enterHighlighted()
        #expect(m.repoID == "r1" && m.query.isEmpty && m.highlighted == 0)
    }
    @Test func typingFiltersProjectsInsideARepo() {
        let m = ProjectPickerModel(groups: groups)
        m.move(1); m.enterHighlighted()
        m.query = "LED"                                                       // case-insensitive
        #expect(m.rows.map(\.id) == ["project:p2", "new:r1"])
        m.query = "zzz"; #expect(m.rows.map(\.id) == ["new:r1"])
        m.query = "pay"                                                       // the repo's own name does not match inside the repo
        #expect(m.rows.map(\.id) == ["new:r1"])
    }
    @Test func escUnwindsQueryThenRepoThenReportsTop() {
        let m = ProjectPickerModel(groups: groups)
        m.move(1); m.enterHighlighted(); m.query = "led"
        #expect(m.back() && m.inRepo == false && m.query.isEmpty)           // one esc leaves the repo and clears the query
        m.query = "x"
        #expect(m.back() && m.query.isEmpty && !m.inRepo)                    // esc clears a search first
        #expect(!m.back())                                                   // esc at the top: caller closes
    }
    @Test func queryChangeResetsHighlightAndMoveClampsBothEnds() {
        let m = ProjectPickerModel(groups: groups)
        m.move(2); #expect(m.highlighted == 2)
        m.query = "w"; #expect(m.highlighted == 0)
        m.move(-5); #expect(m.highlighted == 0)
        m.move(99); #expect(m.highlighted == m.rows.count - 1)
    }
    @Test func emptyAndUnknownStatesAreSafe() {
        let m = ProjectPickerModel(groups: [])
        #expect(m.rows.map(\.id) == ["none", "new:"])
        #expect(!m.enterHighlighted() && m.activate(nil) == nil)
        m.query = "nothing"; #expect(m.rows.map(\.id) == ["new:"])
        m.highlighted = 9; #expect(m.highlightedRow == nil && m.activateHighlighted() == nil)
        m.move(0); #expect(m.highlighted == 0)
    }
    @Test func repoWithoutProjectsStillOffersNewProjectInIt() {
        let m = ProjectPickerModel(groups: groups)
        m.move(2); #expect(m.enterHighlighted())
        #expect(m.rows == [.newProject(repoID: "r2", title: "New project in web")])
        #expect(m.activateHighlighted() == .newProject(repoID: "r2"))
    }
}
