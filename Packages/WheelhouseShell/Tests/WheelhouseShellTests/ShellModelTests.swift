import Testing
import Foundation
import WheelhouseCore
import WheelhouseUI
@testable import WheelhouseShell

@MainActor
struct ShellModelTests {
    static let now = 1_800_000_000
    func suite() -> UserDefaults {
        let name = "wheelhouse.test.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name) ?? .standard
        d.removePersistentDomain(forName: name)
        return d
    }
    func model(_ d: UserDefaults) -> ShellModel { ShellModel(defaults: d, sessions: StaticSession.samples, snapshot: .sample(now: Self.now), now: Self.now) }

    @Test func dockOpenStateIsPerProject() {
        let m = model(suite())
        let ids = m.snapshot.groups.flatMap { $0.live.map(\.id) }
        #expect(ids.count >= 2)
        let a = ids[0], b = ids[1]
        m.selectedProjectID = a; m.layout.dockOpen = true
        m.selectedProjectID = b; #expect(!m.layout.dockOpen, "a project never opened starts minimised")
        m.selectedProjectID = a; #expect(m.layout.dockOpen, "A keeps its open dock")
        m.layout.dockOpen = false
        m.selectedProjectID = b; m.layout.dockOpen = true
        m.selectedProjectID = a; #expect(!m.layout.dockOpen, "A keeps its minimised dock")
    }

    @Test func togglesFlipLayout() {
        let m = model(suite())
        #expect(!m.layout.sidebarCollapsed && !m.layout.dockOpen && m.layout.readerOpen)
        m.toggleSidebar(); m.toggleDock(); m.toggleReader()
        #expect(m.layout.sidebarCollapsed && m.layout.dockOpen && !m.layout.readerOpen)
    }

    @Test func readerCollapsedOnProjectTabAndFocusOpensIt() {
        let m = model(suite())
        m.select(tab: .project)
        #expect(!m.readerVisible)
        m.cycleReaderSize()   // from hidden: opens at focus
        #expect(m.readerVisible && m.readerFocused)
        m.select(tab: .session("s2"))
        #expect(m.readerVisible)   // session tabs use the persisted flag
        m.select(tab: .project)
        #expect(!m.readerVisible)  // back to collapsed
    }

    @Test func persistenceRoundTrip() {
        let d = suite()
        let a = model(d)
        a.toggleSidebar(); a.toggleDock(); a.cycleReaderSize(); a.layout.sidebarWidth = 300
        let b = model(d)
        // focus / full are transient: only "not hidden" persists, and it relaunches as side
        #expect(b.layout.sidebarCollapsed && b.layout.dockOpen && b.readerSize == .side && b.layout.sidebarWidth == 300)
    }

    @Test func layoutDecodeToleratesMissingAndUnknownFields() throws {
        let l = try JSONDecoder().decode(ShellLayout.self, from: Data(#"{"dockOpen":true,"future":1}"#.utf8))
        #expect(l.dockOpen && l.readerOpen && l.sidebarWidth == Metrics.sidebar)
    }

    @Test func persistedWidthsAreClamped() throws {
        let d = suite()
        d.set(try JSONEncoder().encode(ShellLayout(sidebarWidth: 5000, readerWidth: 1)), forKey: ShellModel.layoutKey)
        let m = model(d)
        #expect(m.layout.sidebarWidth == ShellLayout.sidebarRange.upperBound && m.layout.readerWidth == ShellLayout.readerRange.lowerBound)
    }

    @Test func needsYouJumpCyclesAndSelects() {
        let m = model(suite())
        let ids = SidebarSnapshot.sample(now: Self.now).needsYou.map(\.projectId)
        #expect(m.jumpToNextNeedsYou() == ids[0])
        #expect(m.selectedProjectID == ids[0])
        for _ in 1..<ids.count { m.jumpToNextNeedsYou() }
        #expect(m.jumpToNextNeedsYou() == ids[0])   // wraps
    }

    @Test func stubsAreNoOpsThatRecord() {
        let m = model(suite()); let before = m.layout
        m.openCommandBar(); m.newProject(); m.newSession()
        #expect(m.layout == before && m.lastCommand == "newSession")
    }

    #if DEBUG
    @Test func storeSampleDataReachesModel() async throws {
        let m = ShellModel(defaults: suite())
        let store = try WheelhouseStore(path: nil)
        m.attach(store: store)
        #expect(m.snapshot.groups.isEmpty)
        m.loadSampleData()
        for _ in 0..<50 where m.snapshot.groups.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(m.snapshot.liveCount == 8 && m.selectedProjectID != nil)
    }
    #endif
}
