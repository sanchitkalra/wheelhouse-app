import Testing
import SwiftUI
import AppKit
import Foundation
import WheelhouseCore
@testable import WheelhouseShell

// docs/contracts/m5.md 4.1-4.3 unit list. The registry drives menu, table and tests; nothing here synthesises key events.

@MainActor @Suite struct KeyRoutingTests {
    typealias Chord = (key: Character, mods: EventModifiers)
    /// The chord column of the 4.2 table, written out from the contract.
    static let table: [(AppShortcut, Chord, String)] = [
        (.commandBar, ("k", .command), "Command Bar"), (.toggleSidebar, ("b", .command), "Toggle Sidebar"),
        (.toggleReader, ("b", [.command, .option]), "Toggle Reader"), (.readerCycleSize, ("\r", [.shift, .command]), "Reader Size: Side, Focus, Full"),
        (.readerOutline, ("o", [.shift, .command]), "Reader Outline"), (.readerNextTab, ("]", [.shift, .command]), "Next Reader Tab"),
        (.readerPreviousTab, ("[", [.shift, .command]), "Previous Reader Tab"), (.readerToggleDiff, ("d", [.shift, .command]), "Toggle Diff"),
        (.toggleDock, ("j", .command), "Toggle Terminal Dock"), (.closeTab, ("w", .command), "Close Tab"),
        (.reopenTab, ("t", [.shift, .command]), "Reopen Closed Tab"), (.newProject, ("n", .command), "New Project"),
        (.newSession, ("t", .command), "New Session"), (.newThrowaway, ("n", [.shift, .command]), "New Throwaway Session"), (.archiveProject, ("a", [.control, .command]), "Archive Project"),
        (.nextNeedsYou, ("u", .command), "Next Needs-You"), (.switchFocus, ("`", .command), "Switch Agent / Terminal"),
        (.splitPane, ("\\", .command), "Split Center Pane"), (.approvePending, ("\r", [.command, .option]), "Approve Pending Command"),
    ] + (1...9).map { (AppShortcut.selectTab($0), (Character("\($0)"), EventModifiers.command), "Tab \($0)") }

    // MARK: registry
    @Test func registryHasNoDuplicateChords() {
        let keys = AppShortcut.all.map { "\($0.chord.key.character)|\($0.chord.modifiers.rawValue)" }
        #expect(Set(keys).count == keys.count)
        #expect(Set(AppShortcut.all).count == AppShortcut.all.count, "no shortcut listed twice")
        #expect(Set(AppShortcut.all.map(\.title)).count == AppShortcut.all.count, "titles are unique")
        #expect(AppShortcut.all.count == 28)
    }

    @Test func registryMatchesTheContractTable() {
        #expect(AppShortcut.all.count == Self.table.count)
        for (s, c, title) in Self.table {
            #expect(AppShortcut.all.contains(s), "\(title) is registered")
            #expect(s.chord.key.character == c.key && s.chord.modifiers == c.mods, "chord of \(title)")
            #expect(s.title == title)
        }
    }

    @Test func plainCommandReturnIsNotARegisteredChord() {
        // ⌘↩, ↩, esc, ⇧↩ and plain arrows must reach the terminal untouched
        for s in AppShortcut.all {
            let k = s.chord.key.character, m = s.chord.modifiers
            #expect(!(k == "\r" && m == .command), "plain ⌘↩")
            #expect(!(k == "\r" && m.isEmpty) && !(k == "\r" && m == .shift), "↩ / ⇧↩")
            #expect(k != "\u{1B}" && !m.isEmpty, "esc and unmodified keys are not app shortcuts")
        }
    }

    // MARK: table totality
    @Test func everyShortcutHasARowInEveryContext() {
        var rows = 0
        for s in AppShortcut.all {
            for c in KeyContext.allCases {
                let b = KeyRouting.behaviour(s, in: c)
                switch (c, b) {
                case (.terminal, .run), (.dock, .run), (.reader, .run): break
                case (.sheet, .ignored): break
                case (.commandBar, _): #expect(b == ((s == .commandBar || s == .closeTab) ? .run : .ignored), "\(s.title) with the bar open")
                default: Issue.record("\(s.title) in \(c): unexpected \(b)")
                }
                rows += 1
            }
        }
        #expect(rows == AppShortcut.all.count * KeyContext.allCases.count && KeyContext.allCases.count == 5)
    }

    // MARK: ShellCommands generated from the registry (structural: SwiftUI Commands cannot be introspected)
    @Test func shellCommandsMatchRegistry() {
        let src = SourceFiles.text("ShellCommands.swift")
        #expect(src.contains("Button(s.title)") && src.contains(".keyboardShortcut(s.chord.key, modifiers: s.chord.modifiers)") && src.contains("model.perform(s)"))
        for s in AppShortcut.all {
            switch s {
            case .selectTab: #expect(src.contains("item(.selectTab($0))"))
            default:
                let name = "\(s)"
                #expect(src.contains("item(.\(name))"), "menu item for \(name)")
            }
        }
        // no other file defines an app-level key equivalent: only registry-driven items; the rest are sheet-local defaults
        for f in SourceFiles.all where f.name != "ShellCommands.swift" {
            for line in f.text.split(separator: "\n") where line.contains(".keyboardShortcut(") {
                #expect(!line.contains(".keyboardShortcut(\""), "\(f.name): literal key equivalent outside the registry")
            }
        }
    }

    @Test func ignoredMeansDisabledInEveryContext() {
        let src = SourceFiles.text("ShellCommands.swift")
        #expect(src.contains(".disabled(KeyRouting.behaviour(s, in: model.keyContext) == .ignored"))
    }

    // MARK: effects
    struct Sig: Equatable {
        var last: String?
        var layout: ShellLayout
        var split: Bool
        var tab: CenterTab
        var picker: Bool
        var sheet: Bool
        var confirm: Bool
        var dockSeq: Int
        var dockTick: Int
        var presented: Int
        var project: String?
    }
    func sig(_ e: ShellEnv, _ p: FakeCommandBarPresenter) -> Sig {
        let m = e.model
        return Sig(last: m.lastCommand, layout: m.layout, split: m.center.isSplit, tab: m.center.selected, picker: m.agentPickerOpen, sheet: m.newProjectSheet != nil,
                   confirm: m.archiveConfirm != nil, dockSeq: m.dockCommand.seq, dockTick: m.dockFocusTick, presented: p.presented, project: m.selectedProjectID)
    }
    func rig(focus: String?) throws -> (ShellEnv, FakeCommandBarPresenter, FakeApprovalSender, String) {
        let e = try ShellEnv(); let p = FakeCommandBarPresenter(); let s = FakeApprovalSender()
        e.model.commandBarPresenter = p; e.model.approvals.sender = s
        let s1 = try e.runSession()
        e.backend.focused = focus.map { $0 == "agent" ? s1 : $0 }
        return (e, p, s, s1)
    }

    @Test func ignoredShortcutsDoNothingUnderASheet() throws {
        let (e, p, s, _) = try rig(focus: "agent")
        e.model.hooksSheetOpen = true
        #expect(e.model.keyContext == .sheet)
        let before = sig(e, p)
        for sc in AppShortcut.all { e.model.perform(sc) }
        #expect(sig(e, p) == before && s.approved.isEmpty, "nothing reaches the app or the terminal behind a sheet")
    }

    @Test func everyOtherSheetKindAlsoCountsAsModal() throws {
        let (e, _, _, _) = try rig(focus: "agent")
        func modal(_ set: () -> Void, _ clear: () -> Void) { set(); #expect(e.model.keyContext == .sheet); clear(); #expect(e.model.keyContext == .terminal) }
        modal({ e.model.hooksSheetOpen = true }, { e.model.hooksSheetOpen = false })
        modal({ e.model.agentPickerOpen = true }, { e.model.agentPickerOpen = false })
        modal({ e.model.rulesSheetOpen = true }, { e.model.rulesSheetOpen = false })
        modal({ e.model.alwaysAllow = AlwaysAllowRequest(sessionId: "s1", command: "ls") }, { e.model.alwaysAllow = nil })
        modal({ e.model.archiveConfirm = ArchiveConfirm(projectID: "p1", name: "One", openCount: 1) }, { e.model.archiveConfirm = nil })
        e.model.openNewProjectSheet(prefill: nil, repoPath: nil)
        #expect(e.model.newProjectSheet != nil && e.model.keyContext == .sheet)
    }

    @Test func commandBarOpenOnlyCommandKAndCommandWWork() throws {
        let (e, p, _, _) = try rig(focus: "agent")
        e.model.openCommandBar()
        #expect(p.isVisible && e.model.keyContext == .commandBar)
        let before = sig(e, p)
        for sc in AppShortcut.all where sc != .commandBar && sc != .closeTab { e.model.perform(sc) }
        #expect(sig(e, p) == before && p.isVisible)
        e.model.perform(.closeTab)   // ⌘W closes the bar, not the tab
        #expect(!p.isVisible && p.dismissals == [true] && e.manager.sessions.count == 1)
        e.model.perform(.commandBar); #expect(p.isVisible)
        e.model.perform(.commandBar); #expect(!p.isVisible, "⌘K toggles")
    }

    @Test func performEffectsMatchTableTerminalColumn() async throws {
        let (e, p, _, s1) = try rig(focus: "agent")
        let m = e.model
        #expect(m.keyContext == .terminal)
        m.perform(.commandBar); #expect(p.presented == 1 && p.isVisible); m.perform(.commandBar); #expect(!p.isVisible)
        m.perform(.toggleSidebar); #expect(m.layout.sidebarCollapsed)
        m.perform(.toggleReader); #expect(!m.layout.readerOpen)
        m.perform(.toggleReader); #expect(m.layout.readerOpen)
        m.perform(.readerCycleSize); #expect(m.readerSize == .focus)   // side -> focus
        m.perform(.readerCycleSize); #expect(m.readerSize == .full)    // -> full
        m.perform(.readerCycleSize); #expect(m.readerSize == .side)    // -> side
        let tick = m.dockFocusTick
        m.perform(.toggleDock); #expect(m.layout.dockOpen && m.dockFocusTick == tick + 1, "⌘J opens the dock and moves focus into it")
        m.layout.dockOpen = false
        m.perform(.switchFocus); #expect(m.layout.dockOpen && m.dockFocusTick == tick + 2, "⌘` focuses the dock (opens it)")
        m.perform(.newSession); #expect(m.agentPickerOpen && m.dockCommand.seq == 0, "⌘T opens the agent picker")
        m.agentPickerOpen = false
        m.perform(.newProject); #expect(m.newProjectSheet != nil && m.lastCommand == "newProject")
        m.newProjectSheet = nil
        m.perform(.splitPane); #expect(m.center.isSplit && m.lastCommand == "split")
        m.perform(.splitPane); #expect(!m.center.isSplit)
        m.perform(.selectTab(1)); #expect(m.center.selected == .project, "⌘1 = the Project tab")
        m.perform(.selectTab(2)); #expect(m.center.selected == .session(s1))
        m.perform(.selectTab(9)); #expect(m.center.selected == .session(s1), "out of range is ignored")
        m.perform(.archiveProject); #expect(m.archiveConfirm?.projectID == "p1", "archive asks for confirmation while sessions are open")
        m.archiveConfirm = nil
        // ⌘U selects the next waiting project
        let s2 = try e.runSession(project: "p2")
        try e.wait(s2, command: "ls")
        m.perform(.nextNeedsYou); #expect(m.selectedProjectID == "p2")
        // ⌘W closes the session tab of the selected project
        m.select(projectID: "p1"); m.select(tab: .session(s1))
        m.perform(.closeTab)
        #expect(e.manager.sessions[s1] == nil && m.dockCommand.seq == 0)
        #expect(e.backend.released.contains(s1))
        #expect(p.presented == 1 || p.presented == 2)
    }

    @Test func reopenInTerminalColumnReopensLastClosedSession() throws {
        let (e, _, _, _) = try rig(focus: "agent")
        try e.addSession("closed1", start: e.t0 + 50, end: e.t0 + 60)
        e.model.perform(.reopenTab)
        #expect(e.manager.sessions["closed1"] != nil && e.manager.running.contains("closed1"), "⇧⌘T reopens the last closed session")
        #expect(e.model.dockCommand.seq == 0)
    }

    @Test func performEffectsMatchTableDockColumn() async throws {
        let (e, p, _, s1) = try rig(focus: "dock:p1:1")
        let m = e.model
        #expect(m.keyContext == .dock)
        let seq = m.dockCommand.seq
        m.perform(.newSession)
        #expect(m.dockCommand.kind == .new && m.dockCommand.seq == seq + 1 && !m.agentPickerOpen, "⌘T in the dock = a new dock shell")
        m.perform(.closeTab)
        #expect(m.dockCommand.kind == .close && m.dockCommand.seq == seq + 2 && e.manager.sessions[s1] != nil, "⌘W in the dock closes the shell, not the session")
        m.perform(.selectTab(1))
        #expect(m.dockCommand.kind == .select(1) && m.dockCommand.seq == seq + 3 && m.center.selected == .session(s1), "⌘1 in the dock = shell 1, the centre tab is untouched")
        m.perform(.reopenTab)
        #expect(m.dockCommand.kind == .reopen && m.dockCommand.seq == seq + 4, "⇧⌘T in the dock reopens the last closed shell")
        // ⌘J closes the dock and returns focus to the agent
        m.layout.dockOpen = true
        m.perform(.toggleDock)
        #expect(!m.layout.dockOpen)
        await e.until { e.backend.focusCalls.contains(s1) }
        #expect(e.backend.focusCalls.contains(s1), "focus goes back to the agent terminal")
        // ⌘` focuses the agent
        e.backend.focusCalls = []
        m.perform(.switchFocus)
        #expect(e.backend.focusCalls == [s1])
        // shared effects
        m.perform(.toggleSidebar); #expect(m.layout.sidebarCollapsed)
        m.perform(.splitPane); #expect(m.center.isSplit)
        m.perform(.commandBar); #expect(p.isVisible)
    }

    // MARK: approve key (⌥⌘↩)
    @Test func approveWhileArmingIsIgnored() throws {
        _ = NSApplication.shared   // perform(.approvePending) reads NSApp.currentEvent
        let (e, _, sender, s1) = try rig(focus: "agent")
        try e.wait(s1, command: gradleCmd)
        e.model.approvals.apply(.pending(pending("a1", session: s1, cmd: gradleCmd, expires: Int(Date().timeIntervalSince1970) + 28, shown: Date())))
        #expect(e.model.approvals.state(for: "a1") == .arming)
        #expect(e.model.approveSelectedPane() == false && sender.approved.isEmpty, "a press while arming is ignored")
        e.model.perform(.approvePending)
        #expect(sender.approved.isEmpty)
    }

    @Test func approveWhenReadySendsTheEchoAndOnlyOnce() async throws {
        _ = NSApplication.shared
        let e = try ShellEnv()
        let sender = FakeApprovalSender()
        let center = e.model.approvals; center.sender = sender
        let s1 = try e.runSession(); try e.wait(s1, command: gradleCmd)
        center.apply(.pending(pending("a1", session: s1, cmd: gradleCmd, expires: Int(Date().timeIntervalSince1970) + 28, shown: Date())))
        await e.until { center.state(for: "a1") == .ready }
        #expect(center.state(for: "a1") == .ready)
        #expect(e.model.approveSelectedPane() == true)
        #expect(sender.approved.count == 1 && sender.approved[0].id == "a1" && sender.approved[0].command == gradleCmd)
    }

    @Test func approveTargetsFocusedPaneNotOtherSession() async throws {
        let e = try ShellEnv(); let sender = FakeApprovalSender(); e.model.approvals.sender = sender
        let s1 = try e.runSession(), s2 = try e.runSession()
        try e.wait(s1, command: "echo one"); try e.wait(s2, command: "echo two")
        let exp = Int(Date().timeIntervalSince1970) + 28
        let long = Date().addingTimeInterval(-5)   // both long since shown: ready
        e.model.approvals.apply(.pending(pending("A1", session: s1, cmd: "echo one", expires: exp, shown: long)))
        e.model.approvals.apply(.pending(pending("A2", session: s2, cmd: "echo two", expires: exp - 10, shown: long)))   // A2 expires first: "the next one"
        e.model.select(tab: .session(s1))
        await e.until { e.model.approvals.state(for: "A1") == .ready }   // selecting a pane re-arms its bar (0.35 s)
        #expect(e.model.selectedPaneApproval?.id == "A1")
        #expect(e.model.approveSelectedPane() == true)
        #expect(sender.approved.map(\.id) == ["A1"], "the selected pane's own approval, never the soonest-expiring one")
        #expect(sender.approved[0].command == "echo one")
        // a pane with no pending of its own approves nothing, even though other sessions have pendings
        let s3 = try e.runSession()
        e.model.select(tab: .session(s3))
        #expect(e.model.selectedPaneApproval == nil && e.model.approveSelectedPane() == false)
        #expect(sender.approved.count == 1)
        // the Project tab has no session at all
        e.model.select(tab: .project)
        #expect(e.model.selectedPaneApproval == nil && e.model.approveSelectedPane() == false && sender.approved.count == 1)
    }

    @Test func goMenuHasTheApprovalItems() {
        // AMBIGUITY (reported): 3.3 says the item is "enabled only when the selected pane's own session has a ready approval",
        // 4.2 says "approves if ready, else beep" (which needs it enabled). The code enables it on any session pane; not asserted here.
        let src = SourceFiles.text("ShellCommands.swift")
        #expect(src.contains("case .approvePending:"))
        #expect(src.contains("Review Pending Command") && src.contains("Approval Rules…") && src.contains("Always Allow This Command…"))
    }
}
