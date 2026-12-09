import SwiftUI
import AppKit

/// Every app-level shortcut, once. ShellCommands (menu key equivalents), the key table and the tests all read this registry.
public enum AppShortcut: Hashable, Sendable, CaseIterable {
    case commandBar, toggleSidebar, toggleReader, readerCycleSize, toggleDock, closeTab, reopenTab, newProject, newSession, newThrowaway,
         archiveProject, nextNeedsYou, switchFocus, splitPane, approvePending
    case readerOutline, readerNextTab, readerPreviousTab, readerToggleDiff   // M6
    case selectTab(Int)   // 1...9

    public static var all: [AppShortcut] {
        [.commandBar, .toggleSidebar, .toggleReader, .readerCycleSize, .toggleDock, .closeTab, .reopenTab, .newProject, .newSession, .newThrowaway,
         .archiveProject, .nextNeedsYou, .switchFocus, .splitPane, .approvePending,
         .readerOutline, .readerNextTab, .readerPreviousTab, .readerToggleDiff] + (1...9).map { .selectTab($0) }
    }
    public static var allCases: [AppShortcut] { all }

    public var chord: (key: KeyEquivalent, modifiers: EventModifiers) {
        switch self {
        case .commandBar: ("k", .command)
        case .toggleSidebar: ("b", .command)
        case .toggleReader: ("b", [.command, .option])
        case .readerCycleSize: (.return, [.command, .shift])
        case .toggleDock: ("j", .command)
        case .closeTab: ("w", .command)
        case .reopenTab: ("t", [.command, .shift])
        case .newProject: ("n", .command)
        case .newSession: ("t", .command)
        case .newThrowaway: ("n", [.command, .shift])
        case .archiveProject: ("a", [.control, .command])
        case .nextNeedsYou: ("u", .command)
        case .switchFocus: ("`", .command)
        case .splitPane: ("\\", .command)
        case .approvePending: (.return, [.command, .option])
        case .readerOutline: ("o", [.command, .shift])
        case .readerNextTab: ("]", [.command, .shift])
        case .readerPreviousTab: ("[", [.command, .shift])
        case .readerToggleDiff: ("d", [.command, .shift])
        case .selectTab(let n): (KeyEquivalent(Character("\(n)")), .command)
        }
    }
    public var title: String {
        switch self {
        case .commandBar: "Command Bar"
        case .toggleSidebar: "Toggle Sidebar"
        case .toggleReader: "Toggle Reader"
        case .readerCycleSize: "Reader Size: Side, Focus, Full"
        case .toggleDock: "Toggle Terminal Dock"
        case .closeTab: "Close Tab"
        case .reopenTab: "Reopen Closed Tab"
        case .newProject: "New Project"
        case .newSession: "New Session"
        case .newThrowaway: "New Throwaway Session"
        case .archiveProject: "Archive Project"
        case .nextNeedsYou: "Next Needs-You"
        case .switchFocus: "Switch Agent / Terminal"
        case .splitPane: "Split Center Pane"
        case .approvePending: "Approve Pending Command"
        case .readerOutline: "Reader Outline"
        case .readerNextTab: "Next Reader Tab"
        case .readerPreviousTab: "Previous Reader Tab"
        case .readerToggleDiff: "Toggle Diff"
        case .selectTab(let n): "Tab \(n)"
        }
    }
}

/// Where keyboard focus is: decides what a shortcut does (WHEELHOUSE_PLAN/m5.md 4.2).
public enum KeyContext: CaseIterable, Sendable { case terminal, dock, reader, sheet, commandBar }   // `.reader`: first responder is ReaderWebView / the reader header (M6 7.5)

public enum KeyBehaviour: Equatable, Sendable {
    /// The menu item is DISABLED: nothing happens and nothing reaches the terminal or the window behind a sheet/panel.
    case ignored
    /// The shortcut runs (what it does for the dock vs the agent is decided by focus inside `ShellModel.perform`).
    case run
}

/// What the reader-only and full-mode rules need to know (ShellModel supplies it; the static table assumes nothing is available).
public struct ReaderKeyState: Equatable, Sendable {
    public var full = false, visible = false
    public var tabCount = 0
    public var markdownContent = false   // active tab is markdown in content mode: the outline exists
    public var hasDiff = false           // active tab has changes against the base
    public init(full: Bool = false, visible: Bool = false, tabCount: Int = 0, markdownContent: Bool = false, hasDiff: Bool = false) {
        self.full = full; self.visible = visible; self.tabCount = tabCount; self.markdownContent = markdownContent; self.hasDiff = hasDiff
    }
    func allows(_ s: AppShortcut) -> Bool {
        switch s {
        case .readerOutline: visible && markdownContent
        case .readerNextTab, .readerPreviousTab: visible && tabCount > 1
        case .readerToggleDiff: visible && hasDiff
        default: true
        }
    }
}

public enum KeyRouting {
    /// Sheet open: every app shortcut is ignored (sheets have their own keys). Command bar open: only ⌘K (toggle) and ⌘W (close bar) run;
    /// ⌘\ (open in split) is handled by the bar itself, not the menu. Terminal, dock and reader contexts run everything; with `reader`
    /// state given (ShellModel always passes it) the reader-only keys (outline, reader tabs, diff) are disabled and swallowed unless
    /// their precondition holds, and in full the sidebar (⌘B) and approve (⌥⌘↩) are covered, so ignored (R9, m6 7.5).
    public static func behaviour(_ s: AppShortcut, in c: KeyContext, reader: ReaderKeyState? = nil) -> KeyBehaviour {
        switch c {
        case .sheet: return .ignored
        case .commandBar: return (s == .commandBar || s == .closeTab) ? .run : .ignored
        case .terminal, .dock, .reader:
            guard let reader else { return .run }
            if reader.full, s == .toggleSidebar || s == .approvePending { return .ignored }
            return reader.allows(s) ? .run : .ignored
        }
    }
}

extension AppShortcut {
    /// Keys that only mean something to the reader: disabled (and swallowed) when there is nothing for them to act on.
    public var isReaderOnly: Bool { self == .readerOutline || self == .readerNextTab || self == .readerPreviousTab || self == .readerToggleDiff }
    /// Shortcuts that navigate the centre: each first ends full mode (m6 7.5).
    var leavesFull: Bool {
        switch self { case .toggleDock, .switchFocus, .splitPane, .nextNeedsYou, .selectTab: true; default: false }
    }
}

extension ShellModel {
    /// The ONLY entry point ShellCommands calls.
    public func perform(_ s: AppShortcut) {
        guard KeyRouting.behaviour(s, in: keyContext, reader: readerKeyState) == .run else { return }
        if s.leavesFull { leaveFull() }
        switch s {
        case .commandBar: openCommandBar()
        case .toggleSidebar: toggleSidebar()
        case .toggleReader: toggleReader()
        case .readerCycleSize: cycleReaderSize()
        case .toggleDock: toggleDock()
        case .closeTab:
            if commandBarOpen { commandBarPresenter?.dismiss(restoreFocus: true) }
            else if keyContext == .reader { closeReaderTab() }   // the reader's own tab, never a session beneath it
            else { closeCurrent() }
        case .reopenTab: reopenClosedSession()
        case .newProject: newProject()
        case .newSession: newSession()
        case .newThrowaway: openThrowawayPicker()
        case .archiveProject: archiveSelectedProject()
        case .nextNeedsYou: jumpToNextNeedsYou()
        case .switchFocus: toggleFocus()
        case .splitPane: splitCenter()
        case .readerOutline, .readerNextTab, .readerPreviousTab, .readerToggleDiff: performReader(s)
        case .selectTab(let n): selectTab(number: n)
        case .approvePending:   // a held key must not approve: only the first press counts
            if NSApp.currentEvent?.isARepeat == true { return }
            if !approveSelectedPane() { NSSound.beep() }
        }
    }
}
