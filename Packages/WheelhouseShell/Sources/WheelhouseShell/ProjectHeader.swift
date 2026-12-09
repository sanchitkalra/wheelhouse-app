import SwiftUI
import WheelhouseCore
import WheelhouseUI

struct ProjectHeader: View {
    @Environment(\.wheelhouseTheme) private var t
    let data: ProjectViewData, actions: ProjectActions, blocked: Bool
    @State private var renaming = false
    @State private var draft = ""
    @FocusState private var renameFocus: Bool
    private var o: ProjectOverview { data.overview }
    private var throwaway: ThrowawayHeaderModel? { o.project.isThrowaway ? ThrowawayHeaderModel(repo: o.repo, inspection: data.inspection) : nil }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "folder").font(Fonts.icon(11)).foregroundStyle(t.muted.color)
                    Text(o.repo.name).font(Fonts.ui).foregroundStyle(t.muted.color)
                    StatusBadge(throwaway?.badge ?? (data.isArchived ? "Archived" : "Live"), dashed: data.isArchived)
                }
                .accessibilityElement(children: .combine)
                titleRow
                meta
            }
            Spacer(minLength: 0)
            buttons
        }
        .padding(.horizontal, 32).padding(.top, 24).padding(.bottom, 16)
    }

    @ViewBuilder private var titleRow: some View {
        HStack(spacing: 8) {
            if renaming {
                TextField("Project name", text: $draft).textFieldStyle(.plain).font(Fonts.title).foregroundStyle(t.text.color)
                    .focused($renameFocus).onAppear { renameFocus = true }.onSubmit { commitRename() }.onExitCommand { renaming = false }
                    .accessibilityLabel("Project name").frame(maxWidth: 480)
            } else {
                Text(o.project.name).font(Fonts.title).foregroundStyle(t.text.color).lineLimit(1).accessibilityAddTraits(.isHeader)
            }
            ProjectOverflowMenu(data: data, actions: actions, onRename: { draft = o.project.name; renaming = true; renameFocus = true })
        }
    }
    private func commitRename() {
        let n = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty && n != o.project.name { actions.onRename(n) }
        renaming = false
    }

    private var meta: some View {
        HStack(spacing: 16) {
            if let th = throwaway {
                Text(th.checkout).font(Fonts.mono(11.5)).foregroundStyle(t.muted.color).lineLimit(1).truncationMode(.middle)
            }
            if let b = throwaway != nil ? throwaway?.branch : o.project.branch {
                HStack(spacing: 6) { Image(systemName: "arrow.triangle.branch").font(Fonts.icon(10)); Text(b).font(Fonts.mono(11.5)) }
                    .foregroundStyle(t.secondary.color).accessibilityElement(children: .combine).accessibilityLabel("Branch \(b)")
            }
            if throwaway == nil, let w = o.project.worktreePath {
                Text("worktree \(ProjectFormat.tilde(w))").font(Fonts.mono(11.5)).foregroundStyle(t.muted.color).lineLimit(1).truncationMode(.middle)
            }
            Text("Created \(ProjectFormat.date(o.project.createdAt, "MMM d", calendar: data.calendar))").font(Fonts.uiSmall).foregroundStyle(t.muted.color)
            Text("\(o.sessionCount) session\(o.sessionCount == 1 ? "" : "s")").font(Fonts.uiSmall).foregroundStyle(t.muted.color)
            ForEach(throwaway != nil ? [] : (data.inspection?.docs ?? [])) { d in
                Button { actions.onOpenDoc(d) } label: {
                    HStack(spacing: 5) { Image(systemName: "doc").font(Fonts.icon(10)); Text(d.label).underline() }
                        .font(Fonts.uiSmall).foregroundStyle(t.secondary.color)
                }
                .buttonStyle(.plain).help("Open \(d.label)").accessibilityLabel("Open \(d.label)")
            }
        }
        .lineLimit(1)
    }

    @ViewBuilder private var buttons: some View {
        let hint = blocked ? "Fix the project folder first" : nil
        HStack(spacing: 8) {
            if data.isArchived {
                Button(action: actions.onResumeProject) { WheelhouseButtonLabel("Resume project", hint: "↩", primary: true) }
                    .buttonStyle(.plain).keyboardShortcut(.defaultAction).help("Resume project  ↩").accessibilityLabel("Resume project")
            } else {
                newSession.disabled(blocked).help(hint ?? "New session  ⌘T")
                if o.resumeTargetId != nil {   // nothing to resume: the empty state says how to start
                    Button(action: actions.onResumeLast) { WheelhouseButtonLabel("Resume last", hint: "↩", primary: true) }
                        .buttonStyle(.plain).keyboardShortcut(.defaultAction).disabled(blocked)
                        .help(hint ?? "Resume last session  ↩").accessibilityLabel("Resume last")
                }
                if throwaway == nil {   // the main checkout is never archived
                    Button(action: actions.onArchive) { WheelhouseButtonLabel("Archive", systemImage: "archivebox", hint: "⌃⌘A") }
                        .buttonStyle(.plain).help("Archive project  ⌃⌘A").accessibilityLabel("Archive project")
                }
            }
        }
    }
    /// Always the picker (same as ⌘T): the installed agents and the normal/bypass choice live there.
    private var newSession: some View {
        Button { actions.onNewSession(.claude) } label: { WheelhouseButtonLabel("New session", systemImage: "plus", hint: "⌘T") }
            .buttonStyle(.plain).accessibilityLabel("New session")
    }
}
