import Testing
import Foundation
import WheelhouseCore
import WheelhouseReader
import WheelhouseUI
import WheelhouseTerminal
@testable import WheelhouseShell

@MainActor @Suite struct ReaderShellCTests {
    func model() -> ShellModel {
        let d = UserDefaults(suiteName: "wheelhouse.c.\(UUID().uuidString)")!
        return ShellModel(defaults: d, sessions: StaticSession.samples, snapshot: .sample(now: 1_800_000_000), now: 1_800_000_000)
    }
    func fakes(_ m: ShellModel) -> (probe: FakeFileProbe, urls: FakeURLOpener) {
        (m.readerServices.probe as! FakeFileProbe, m.readerServices.urls as! FakeURLOpener)
    }

    // MARK: slots and sizes
    @Test func sizesFollowTheMachineAndPersistOnlyNotHidden() {
        let m = model()
        #expect(m.readerSize == .side && m.layout.readerOpen)
        m.toggleReader(); #expect(m.readerSize == .hidden && !m.layout.readerOpen)
        m.cycleReaderSize(); #expect(m.readerSize == .focus && m.layout.readerOpen)
        m.cycleReaderSize(); #expect(m.readerSize == .full && m.readerIsFull)
        m.cycleReaderSize(); #expect(m.readerSize == .side)
        m.layout.readerOpen = false; #expect(m.readerSize == .hidden)   // written directly (restore / tests)
    }
    @Test func projectTabStartsCollapsedAndSlotsAreIndependent() {
        let m = model()
        m.select(tab: .project); #expect(!m.readerVisible)
        m.cycleReaderSize(); #expect(m.readerSize == .focus)
        m.select(tab: .session("s1")); #expect(m.readerSize == .side)
        m.select(tab: .project); #expect(!m.readerVisible, "re-selecting the Project tab collapses it again")
    }
    @Test func fullKeepsCoveredSizeAndEndsOnCentreSelections() {
        let m = model()
        m.cycleReaderSize(); #expect(m.readerSize == .focus)
        m.toggleReaderFull(); #expect(m.readerIsFull && m.readerCoveredFrom == .focus)
        m.toggleReaderFull(); #expect(m.readerSize == .focus)
        for end in [{ m.select(tab: .session("s2")) }, { m.select(tab: .project) }, { m.toggleDock() }, { m.splitCenter() }, { m.focusSelectedTerminal() }] {
            m.select(tab: .session("s1")); m.toggleReaderFull(); #expect(m.readerIsFull)
            end(); #expect(!m.readerIsFull)
        }
        m.toggleReader()
        m.toggleReaderFull(); #expect(m.readerCoveredFrom == .hidden, "hidden -> full keeps the hidden geometry beneath")
        m.escapeReader(); #expect(m.readerSize == .side)
    }
    @Test func escapeOnlyActsInFull() {
        let m = model(); m.cycleReaderSize()
        m.escapeReader(); #expect(m.readerSize == .focus)
        m.toggleReaderFull(); m.escapeReader(); #expect(m.readerSize == .focus)
    }

    // MARK: key routing
    @Test func fullDisablesSidebarAndApproveOnly() {
        let full = ReaderKeyState(full: true, visible: true)
        for c in [KeyContext.terminal, .dock, .reader] {
            #expect(KeyRouting.behaviour(.toggleSidebar, in: c, reader: full) == .ignored && KeyRouting.behaviour(.approvePending, in: c, reader: full) == .ignored)
            #expect(KeyRouting.behaviour(.toggleSidebar, in: c, reader: ReaderKeyState(visible: true)) == .run)
            for s in [AppShortcut.commandBar, .toggleReader, .readerCycleSize, .toggleDock, .nextNeedsYou, .selectTab(1), .newSession] {
                #expect(KeyRouting.behaviour(s, in: c, reader: full) == .run, "\(s.title) still works in full")
            }
        }
    }
    @Test func readerOnlyKeysNeedTheirPrecondition() {
        let none = ReaderKeyState(visible: true), md = ReaderKeyState(visible: true, tabCount: 2, markdownContent: true, hasDiff: true)
        for s in [AppShortcut.readerOutline, .readerNextTab, .readerPreviousTab, .readerToggleDiff] {
            #expect(KeyRouting.behaviour(s, in: .terminal, reader: none) == .ignored && KeyRouting.behaviour(s, in: .reader, reader: none) == .ignored)
            #expect(KeyRouting.behaviour(s, in: .terminal, reader: md) == .run && KeyRouting.behaviour(s, in: .reader, reader: md) == .run)
            #expect(KeyRouting.behaviour(s, in: .sheet, reader: md) == .ignored && KeyRouting.behaviour(s, in: .commandBar, reader: md) == .ignored)
        }
        #expect(KeyRouting.behaviour(.readerOutline, in: .terminal, reader: ReaderKeyState(visible: false, markdownContent: true)) == .ignored, "hidden reader has no outline")
    }
    @Test func keyContextIsReaderWhenFocusedOrFull() {
        let m = model()
        #expect(m.keyContext == .terminal)
        m.readerFocusChanged(true); #expect(m.keyContext == .reader)
        m.readerFocusChanged(false); m.toggleReaderFull(); #expect(m.keyContext == .reader, "no terminal can have the keyboard in full")
    }
    @Test func performSizeShortcutsAndLeaveFull() {
        let m = model()
        m.perform(.readerCycleSize); #expect(m.readerSize == .focus)
        m.perform(.readerCycleSize); #expect(m.readerIsFull)
        m.perform(.toggleSidebar); #expect(!m.layout.sidebarCollapsed, "⌘B is covered in full")
        m.perform(.toggleDock); #expect(!m.readerIsFull && m.layout.dockOpen)
        m.perform(.toggleReader); #expect(m.readerSize == .hidden)
        m.perform(.readerOutline); #expect(!m.readerOutlineOpen, "no markdown tab: nothing happens")
    }
    @Test func closeTabInReaderContextClosesReaderTabOnly() {
        let m = model(); let (probe, _) = fakes(m)
        let reader = m.activeReaderModel!
        probe.files["/w/a.md"] = .regular
        m.openInReader(.file(path: "/w/a.md", line: nil, column: nil), origin: .userAction)
        #expect(reader.tabs.count == 1)
        m.readerFocusChanged(true); m.perform(.closeTab); #expect(reader.tabs.isEmpty)
        let tabs = m.center.tabs
        m.perform(.closeTab); #expect(m.center.tabs == tabs, "no reader tab: ⌘W closes nothing")
    }

    // MARK: opening
    @Test func closingLastReaderTabHidesPane() {
        let m = model(); let (probe, _) = fakes(m)
        probe.files["/w/a.md"] = .regular
        #expect(m.openInReader(.file(path: "/w/a.md", line: nil, column: nil), origin: .userAction))
        let reader = m.activeReaderModel!
        #expect(m.readerVisible)
        reader.close(reader.activeID!)
        #expect(reader.tabs.isEmpty && !m.readerVisible)
    }
    @Test func terminalLinksResolveAgainstTheTerminalsCwd() {
        let m = model(); let (probe, urls) = fakes(m)
        let pid = m.selectedProjectID!, cwd = m.selectedCwd!
        probe.files[cwd + "/src/Foo.swift"] = .regular
        m.toggleReader(); #expect(m.readerSize == .hidden)
        m.terminalDidActivateLink(TerminalLink(raw: "src/Foo.swift:42:7", kind: .text), in: "dock:\(pid):1")
        let tab = m.activeReaderModel?.activeTab
        #expect(tab?.path == cwd + "/src/Foo.swift" && tab?.pendingLine == 42 && m.readerSize == .side, "opening while hidden reveals at side")
        m.terminalDidActivateLink(TerminalLink(raw: "nope/missing.swift", kind: .text), in: "dock:\(pid):1")
        m.terminalDidActivateLink(TerminalLink(raw: "mailto:a@b.c", kind: .text), in: "dock:\(pid):1")
        #expect(m.activeReaderModel?.tabs.count == 1)
        m.terminalDidActivateLink(TerminalLink(raw: "https://example.com/x", kind: .text), in: "dock:\(pid):1")
        #expect(urls.calls == [.browser(URL(string: "https://example.com/x")!)] && m.activeReaderModel?.tabs.count == 1)
    }
    @Test func openingWhileFullStaysFull_andUnknownTerminalIsIgnored() {
        let m = model(); let (probe, _) = fakes(m); let pid = m.selectedProjectID!, cwd = m.selectedCwd!
        probe.files[cwd + "/a.md"] = .regular
        m.toggleReaderFull()
        m.terminalDidActivateLink(TerminalLink(raw: "a.md", kind: .text), in: "dock:\(pid):1")
        #expect(m.readerIsFull && m.activeReaderModel?.tabs.count == 1)
        m.terminalDidActivateLink(TerminalLink(raw: "a.md", kind: .text), in: "nonsense")
        #expect(m.activeReaderModel?.tabs.count == 1)
    }
    @Test func projectTabOpensItsOwnSlot() {
        let m = model(); let (probe, _) = fakes(m); let pid = m.selectedProjectID!, cwd = m.selectedCwd!
        probe.files[cwd + "/a.md"] = .regular
        m.select(tab: .project); #expect(!m.readerVisible)
        m.terminalDidActivateLink(TerminalLink(raw: "a.md", kind: .text), in: "dock:\(pid):1")
        #expect(m.readerProjectSlot.size == .side && m.readerSessionSlot.size == .side)
    }

    // MARK: chrome data
    @Test func tabItemsSpeakTheirState() {
        var t = ReaderTab(id: "1", source: .file(path: "/w/PLAN.md"), kind: .markdown, openedAt: Date())
        #expect(ReaderTabItem.items([t], activeID: "1").first?.label == "PLAN.md")
        t.freshness = .editing(since: Date()); #expect(ReaderTabItem.items([t], activeID: nil).first?.label == "PLAN.md, editing")
        t.load = .deleted; #expect(ReaderTabItem.items([t], activeID: nil).first?.label == "PLAN.md, deleted")
    }
    @Test func pathLineAndNotices() {
        var t = ReaderTab(id: "1", source: .file(path: "/w/docs/PLAN.md"), kind: .markdown, openedAt: Date(timeIntervalSince1970: 0))
        t.updatedAt = Date(timeIntervalSince1970: 100); t.freshness = .editing(since: Date()); t.hasDiff = .changes(baseLabel: "main"); t.mode = .diff
        #expect(ReaderPathLine.text(for: t, worktree: "/w", home: "/h", now: Date(timeIntervalSince1970: 104)) == "docs/PLAN.md · updated 4s ago · editing · vs main")
        #expect(ReaderPathLine.displayPath("/h/x/y.md", worktree: "/w", home: "/h") == "~/x/y.md")
        t.load = .failed(.binary); #expect(ReaderNotice.make(t) == .cantPreview)
        t.load = .deleted; #expect(ReaderNotice.make(t)?.message == "File deleted. It will reappear here if it comes back.")
        t.load = .ready; #expect(ReaderNotice.make(t) == nil)
        #expect(ReaderNoticeView.action(forPath: "/w/run.command") == .reveal && ReaderNoticeView.action(forPath: "/w/a.pdf") == .open)
    }
    @Test func needsYouBadgeRules() {
        #expect(!NeedsYouBadgeSpec.isVisible(count: 0, size: .full) && !NeedsYouBadgeSpec.isVisible(count: 2, size: .side) && NeedsYouBadgeSpec.isVisible(count: 2, size: .full))
        #expect(NeedsYouBadgeSpec.text(2) == "2 need you" && NeedsYouBadgeSpec.text(1) == "1 needs you")
        #expect(NeedsYouBadgeSpec.label(2) == "Sessions waiting for you: 2. Press command U to jump.")
        #expect(NeedsYouBadgeSpec.shouldAnnounce(old: 1, new: 2, size: .full) && !NeedsYouBadgeSpec.shouldAnnounce(old: 2, new: 1, size: .full) && !NeedsYouBadgeSpec.shouldAnnounce(old: 1, new: 2, size: .side))
        #expect(NeedsYouBadgeSpec.announcement(2) == "2 sessions need you")
    }
    @Test func glyphFollowsFullState() {
        #expect(ReaderGlyph.shown(isFull: false) == .expand && ReaderGlyph.shown(isFull: true) == .collapse)
    }
    @Test func outlineFilter() {
        let items = [OutlineItem(id: "a", level: 1, title: "Plan"), OutlineItem(id: "b", level: 2, title: "Schema")]
        #expect(OutlineFilter.apply(items, query: "sch").map(\.id) == ["b"] && OutlineFilter.apply(items, query: " ").count == 2)
        #expect(OutlineFilter.move(0, by: -1, count: 2) == 0 && OutlineFilter.move(1, by: 1, count: 2) == 1 && OutlineFilter.move(0, by: 1, count: 0) == 0)
    }
}
