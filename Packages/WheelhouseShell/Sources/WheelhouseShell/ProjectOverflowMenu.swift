import SwiftUI
import WheelhouseCore
import WheelhouseUI

/// "…" next to the project name. A popover (not an AppKit Menu) so it renders in snapshots and stays token-styled.
struct ProjectOverflowMenu: View {
    @Environment(\.wheelhouseTheme) private var t
    let data: ProjectViewData, actions: ProjectActions, onRename: () -> Void
    @State private var open = false
    @State private var confirmDelete = false
    @State private var clearCount: Int?   // non-nil = the "Clear empty sessions" confirmation is showing
    private var canDelete: Bool { !data.overview.project.isThrowaway && data.isArchived && data.overview.project.worktreePath != nil && data.inspection?.status.health == .ok }
    var body: some View {
        ShellIconButton("ellipsis", label: "Project actions", help: "Project actions") { open = true }
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    if !data.isArchived {
                        if !data.overview.project.isThrowaway {
                            item("Rename…", "pencil") { onRename() }
                            item("Archive project", "archivebox") { actions.onArchive() }
                        }
                        item("Clear empty sessions…", "tray") { clearCount = actions.emptySessionCount() }
                    }
                    if canDelete { item("Delete worktree…", "trash") { confirmDelete = true } }
                    if data.isArchived && !canDelete { Text("No actions").font(Fonts.uiSmall).foregroundStyle(t.muted.color).padding(8) }
                }
                .padding(4).frame(width: 190)
            }
            .sheet(isPresented: Binding(get: { clearCount != nil }, set: { if !$0 { clearCount = nil } })) {
                let n = clearCount ?? 0
                ConfirmSheet(title: clearTitle, message: n > 0 ? "Deletes their history. Sessions that never got a prompt are removed; todos are untouched." : "Ended sessions that never got a prompt show up here.",
                             confirmTitle: "Clear", destructive: true, cancelTitle: n > 0 ? "Cancel" : "OK", showsConfirm: n > 0,
                             onCancel: { clearCount = nil }, onConfirm: { clearCount = nil; actions.onClearEmptySessions() })
            }
            .sheet(isPresented: $confirmDelete) {
                DeleteWorktreeSheet(path: data.overview.project.worktreePath ?? "", branch: data.overview.project.branch,
                                    onCancel: { confirmDelete = false }, onConfirm: { b in confirmDelete = false; actions.onDeleteWorktree(b) })
            }
    }
    private var clearTitle: String {
        let n = clearCount ?? 0
        return n == 0 ? "No empty sessions" : "Clear \(n) empty session\(n == 1 ? "" : "s")?"
    }
    private func item(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        ActionRow(title, systemImage: icon) { open = false; run() }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "Delete worktree?" with an unchecked "Also delete branch" box.
struct DeleteWorktreeSheet: View {
    @Environment(\.wheelhouseTheme) private var t
    let path: String, branch: String?, onCancel: () -> Void, onConfirm: (Bool) -> Void
    @State private var alsoBranch = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Delete worktree?").font(Fonts.uiMedium).foregroundStyle(t.text.color)
            Text("Removes \(path) from disk. Ignored files such as .env and node_modules go with it. The branch stays unless you tick the box below. Fails if there are uncommitted changes.")
                .font(Fonts.uiSmall).foregroundStyle(t.secondary.color).fixedSize(horizontal: false, vertical: true)
            if let branch { Toggle("Also delete branch \(branch)", isOn: $alsoBranch).font(Fonts.ui).toggleStyle(.checkbox) }
            ConfirmButtons(confirmTitle: "Delete", destructive: true, onCancel: onCancel, onConfirm: { onConfirm(alsoBranch) })
        }
        .padding(20).frame(width: 400).background(t.panel.color)
    }
}
