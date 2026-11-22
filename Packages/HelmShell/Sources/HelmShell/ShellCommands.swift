import SwiftUI

/// Menu key equivalents: they fire before a focused terminal view sees the key.
public struct ShellCommands: Commands {
    let model: ShellModel
    public init(model: ShellModel) { self.model = model }
    public var body: some Commands {
        CommandGroup(replacing: .sidebar) {
            Button("Toggle Sidebar") { model.toggleSidebar() }.keyboardShortcut("b", modifiers: .command)
            Button("Toggle Reader") { model.toggleReader() }.keyboardShortcut("b", modifiers: [.command, .option])
            Button("Reader Focus Mode") { model.toggleReaderFocus() }.keyboardShortcut(.return, modifiers: [.command, .shift])
            Button("Toggle Terminal Dock") { model.toggleDock() }.keyboardShortcut("j", modifiers: .command)
        }
        CommandGroup(replacing: .saveItem) {   // File ▸ Close: closes the tab, not the window
            Button("Close Tab") { model.closeCurrent() }.keyboardShortcut("w", modifiers: .command)
            Button("Reopen Closed Tab") { model.reopenClosedSession() }.keyboardShortcut("t", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .newItem) {
            Button("New Project") { model.newProject() }.keyboardShortcut("n", modifiers: .command)
            Button("New Session") { model.newSession() }.keyboardShortcut("t", modifiers: .command)
        }
        CommandGroup(after: .help) {
            Button("Set up hooks…") { model.hooksSheetOpen = true }
        }
        CommandMenu("Go") {
            Button("Archive Project") { model.archiveSelectedProject() }.keyboardShortcut("a", modifiers: [.control, .command])
                .disabled(model.selectedProjectID == nil || model.viewedArchivedID != nil)
            Button("Command Bar") { model.openCommandBar() }.keyboardShortcut("k", modifiers: .command)
            Button("Next Needs-You") { model.jumpToNextNeedsYou() }.keyboardShortcut("u", modifiers: .command)
            Button("Switch Agent / Terminal") { model.toggleFocus() }.keyboardShortcut("`", modifiers: .command)
            Button("Split Center Pane") { model.splitCenter() }.keyboardShortcut("\\", modifiers: .command)
            ForEach(1...9, id: \.self) { n in   // ⌘1–⌘9 = nth centre tab, Project first
                Button("Tab \(n)") { model.selectTab(number: n) }.keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: .command)
            }
        }
    }
}
