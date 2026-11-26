import SwiftUI
import AppKit

/// Every app-level shortcut, once. ShellCommands (menu key equivalents), the key table and the tests all read this registry.
public enum AppShortcut: Hashable, Sendable, CaseIterable {
    case commandBar, toggleSidebar, toggleReader, readerCycleSize, toggleDock, closeTab, reopenTab, newProject, newSession,
         archiveProject, nextNeedsYou, switchFocus, splitPane, approvePending
    case readerOutline, readerNextTab, readerPreviousTab, readerToggleDiff   // M6
    case selectTab(Int)   // 1...9

    public static var all: [AppShortcut] {
        [.commandBar, .toggleSidebar, .toggleReader, .readerCycleSize, .toggleDock, .closeTab, .reopenTab, .newProject, .newSession,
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

/// Where keyboard focus is: decides what a shortcut does (HELM_PLAN/m5.md 4.2).
public enum KeyContext: CaseIterable, Sendable { case terminal, dock, reader, sheet, commandBar }   // `.reader`: first responder is ReaderWebView / the reader header (M6 7.5)

public enum KeyBehaviour: Equatable, Sendable {
    /// The menu item is DISABLED: nothing happens and nothing reaches the terminal or the window behind a sheet/panel.
    case ignored
    /// The shortcut runs (what it does for the dock vs the agent is decided by focus inside `ShellModel.perform`).
    case run
}

public enum KeyRouting {
    /// Sheet open: every app shortcut is ignored (sheets have their own keys). Command bar open: only ⌘K (toggle) and ⌘W (close bar) run;
    /// ⌘\ (open in split) is handled by the bar itself, not the menu.
    public static func behaviour(_ s: AppShortcut, in c: KeyContext) -> KeyBehaviour {
        switch c {
        case .terminal, .dock, .reader: .run   // TODO(owner C): reader-only keys outside their context, ⌘B / ⌥⌘↩ in full (m6 7.5)
        case .sheet: .ignored
        case .commandBar: (s == .commandBar || s == .closeTab) ? .run : .ignored
        }
    }
}

extension ShellModel {
    /// The ONLY entry point ShellCommands calls.
    public func perform(_ s: AppShortcut) {
        guard KeyRouting.behaviour(s, in: keyContext) == .run else { return }
        switch s {
        case .commandBar: openCommandBar()
        case .toggleSidebar: toggleSidebar()
        case .toggleReader: toggleReader()
        case .readerCycleSize: toggleReaderFocus()   // TODO(owner C): ReaderSizeState.cycle()
        case .toggleDock: toggleDock()
        case .closeTab: if commandBarOpen { commandBarPresenter?.dismiss(restoreFocus: true) } else { closeCurrent() }
        case .reopenTab: reopenClosedSession()
        case .newProject: newProject()
        case .newSession: newSession()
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
