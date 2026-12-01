import Testing
import Foundation
@testable import WheelhouseShell

struct CenterLayoutTests {
    func make() -> CenterLayout { CenterLayout(tabs: [.session("a"), .session("b"), .session("c")]) }

    @Test func projectIsFirstAndCommandNumbersMapToTabs() {
        var l = make()
        #expect(l.tabs.first == .project && l.selected == .project)
        let r3 = l.select(number: 3); #expect(r3); #expect(l.selected == .session("b"))
        let r1 = l.select(number: 1); #expect(r1); #expect(l.selected == .project)
        let r5 = l.select(number: 5); #expect(!r5); let r0 = l.select(number: 0); #expect(!r0); #expect(l.selected == .project)
    }
    @Test func splitIsMaxTwoAndToggles() {
        var l = make(); l.select(number: 2)
        l.toggleSplit()
        #expect(l.panes == [.session("a"), .session("b")] && l.focusedPane == 1)
        l.toggleSplit()
        #expect(l.panes == [.session("b")] && l.focusedPane == 0)
        var one = CenterLayout(); one.toggleSplit(); #expect(one.panes.count == 1)
    }
    @Test func selectFocusesVisiblePaneElseReplacesFocused() {
        var l = make(); l.select(number: 2); l.toggleSplit()   // panes a|b, focus b
        l.select(.session("a")); #expect(l.focusedPane == 0 && l.panes.count == 2)
        l.select(.session("c")); #expect(l.panes == [.session("c"), .session("b")])
        l.focusPane(9); #expect(l.focusedPane == 0)
    }
    @Test func closeTabRules() {
        var l = make(); l.closeTab(.project); #expect(l.tabs.count == 4)
        l.select(number: 3); l.closeTab(.session("b"))
        #expect(l.selected == .session("a") && l.tabs == [.project, .session("a"), .session("c")])
        l.select(number: 2); l.toggleSplit(); l.closeTab(.session("c"))   // pane c collapses
        #expect(l.panes == [.session("a")])
        l.closeTab(.session("a")); #expect(l.selected == .project)
    }
    @Test func fractionClampsAndReconcile() {
        var l = make(); l.splitFraction = 0.01; #expect(l.splitFraction == 0.2)
        l.splitFraction = 5; #expect(l.splitFraction == 0.8)
        l.reconcile(sessionIDs: ["b", "z"]); #expect(l.tabs == [.project, .session("b"), .session("z")])
    }
}

@MainActor
struct CenterWiringTests {
    func model() -> ShellModel { ShellModel(defaults: UserDefaults(suiteName: "wheelhouse.t.\(UUID().uuidString)") ?? .standard, sessions: StaticSession.samples) }
    @Test func commandNumberSelectsTabAndSplitFollowsFocus() {
        let m = model()
        m.selectTab(number: 1); #expect(m.selectedTab == .project)
        m.selectTab(number: 3); #expect(m.selectedTab == .session("s2"))
        m.selectTab(number: 9); #expect(m.selectedTab == .session("s2"))
        m.splitCenter(); #expect(m.center.isSplit && m.selectedTab == m.center.selected)
        m.splitCenter(); #expect(!m.center.isSplit)
    }
    @Test func dockTabs() {
        var d = DockState(); let a = d.add(), b = d.add()
        #expect(d.selected == b.id); d.close(b.id); #expect(d.selected == a.id); d.close(a.id); #expect(d.selected == nil)
    }
}
