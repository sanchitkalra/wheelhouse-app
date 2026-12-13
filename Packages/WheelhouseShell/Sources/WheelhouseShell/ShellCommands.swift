import SwiftUI
import WheelhouseCore

/// Menu key equivalents: they fire before a focused terminal view sees the key. Generated from `AppShortcut.all`
/// (one registry); `.ignored` in the current key context disables the item so nothing leaks to the terminal.
public struct ShellCommands: Commands {
    let model: ShellModel
    public init(model: ShellModel) { self.model = model }

    private func item(_ s: AppShortcut) -> some View {
        Button(s.title) { model.perform(s) }
            .keyboardShortcut(s.chord.key, modifiers: s.chord.modifiers)
            .disabled(KeyRouting.behaviour(s, in: model.keyContext) == .ignored || !extraEnabled(s))
    }
    /// Availability beyond the context table.
    private func extraEnabled(_ s: AppShortcut) -> Bool {
        guard KeyRouting.behaviour(s, in: model.keyContext, reader: model.readerKeyState) == .run else { return false }   // reader-only keys, full mode
        return switch s {
        case .archiveProject: model.selectedProjectID.map { !Throwaway.isThrowaway(projectID: $0) } == true && model.viewedArchivedID == nil
        case .approvePending: model.selectedPaneSessionID != nil   // enabled on any session pane: nothing approvable / arming beeps inside perform
        case .newThrowaway: model.throwawayContextRepo != nil
        default: true
        }
    }
    private var plainEnabled: Bool { model.keyContext == .terminal || model.keyContext == .dock }

    public var body: some Commands {
        CommandGroup(replacing: .sidebar) {
            item(.toggleSidebar); item(.toggleReader); item(.readerCycleSize); item(.toggleDock)
            item(.readerOutline); item(.readerNextTab); item(.readerPreviousTab); item(.readerToggleDiff)
        }
        CommandGroup(replacing: .saveItem) {   // File ▸ Close: closes the tab, not the window
            item(.closeTab); item(.reopenTab)
        }
        CommandGroup(replacing: .newItem) {
            item(.newProject); item(.newSession); item(.newThrowaway)
        }
        CommandGroup(after: .appSettings) {
            Button("Check for Updates…") { model.updater?.checkForUpdates() }.disabled(model.updater == nil)
            Toggle("Check for Updates Automatically", isOn: Binding(get: { model.updater?.automaticChecks ?? false }, set: { model.updater?.automaticChecks = $0 }))
                .disabled(model.updater == nil)
        }
        CommandGroup(after: .help) {
            Button("Set up hooks…") { model.hooksSheetOpen = true }.disabled(!plainEnabled)
        }
        CommandMenu("Go") {
            item(.archiveProject); item(.commandBar); item(.nextNeedsYou); item(.switchFocus); item(.splitPane)
            ForEach(1...9, id: \.self) { item(.selectTab($0)) }   // ⌘1–⌘9 = nth centre tab, Project first
            Divider()
            item(.approvePending)
            Button("Review Pending Command") { model.reviewSelectedPane() }.disabled(!plainEnabled || model.selectedPaneApproval == nil)
            Button("Always Allow This Command…") { model.requestAlwaysAllow() }.disabled(!plainEnabled || !model.canAlwaysAllowSelected)
            Button("Approval Rules…") { model.rulesSheetOpen = true }.disabled(!plainEnabled)
        }
    }
}
