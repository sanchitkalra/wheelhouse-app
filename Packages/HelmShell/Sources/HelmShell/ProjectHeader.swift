import SwiftUI
import HelmCore
import HelmUI

struct ProjectHeader: View {
    @Environment(\.helmTheme) private var t
    let data: ProjectViewData, actions: ProjectActions, blocked: Bool
    @State private var renaming = false
    @State private var draft = ""
    @FocusState private var renameFocus: Bool
    private var o: ProjectOverview { data.overview }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "folder").font(Fonts.icon(11)).foregroundStyle(t.muted.color)
                    Text(o.repo.name).font(Fonts.ui).foregroundStyle(t.muted.color)
                    StatusBadge(data.isArchived ? "Archived" : "Live", dashed: data.isArchived)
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
            if let b = o.project.branch {
                HStack(spacing: 6) { Image(systemName: "arrow.triangle.branch").font(Fonts.icon(10)); Text(b).font(Fonts.mono(11.5)) }
                    .foregroundStyle(t.secondary.color).accessibilityElement(children: .combine).accessibilityLabel("Branch \(b)")
            }
            if let w = o.project.worktreePath {
                Text("worktree \(ProjectFormat.tilde(w))").font(Fonts.mono(11.5)).foregroundStyle(t.muted.color).lineLimit(1).truncationMode(.middle)
            }
            Text("Created \(ProjectFormat.date(o.project.createdAt, "MMM d", calendar: data.calendar))").font(Fonts.uiSmall).foregroundStyle(t.muted.color)
            Text("\(o.sessionCount) session\(o.sessionCount == 1 ? "" : "s")").font(Fonts.uiSmall).foregroundStyle(t.muted.color)
            ForEach(data.inspection?.docs ?? []) { d in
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
                Button(action: actions.onResumeProject) { HelmButtonLabel("Resume project", hint: "↩", primary: true) }
                    .buttonStyle(.plain).keyboardShortcut(.defaultAction).help("Resume project  ↩").accessibilityLabel("Resume project")
            } else {
                newSession.disabled(blocked).help(hint ?? "New session  ⌘T")
                let none = o.resumeTargetId == nil
                Button(action: actions.onResumeLast) { HelmButtonLabel("Resume last", hint: "↩", primary: true) }
                    .buttonStyle(.plain).keyboardShortcut(.defaultAction).disabled(blocked || none)
                    .help(hint ?? (none ? "No sessions yet" : "Resume last session  ↩")).accessibilityLabel("Resume last")
            }
        }
    }
    @ViewBuilder private var newSession: some View {
        if actions.agents.count > 1 {
            Menu {
                ForEach(actions.agents, id: \.self) { a in
                    Button(a == .other ? "Fake agent (test)" : "New \(a.displayName) session") { actions.onNewSession(a) }
                }
            } label: { HelmButtonLabel("New session", systemImage: "plus", hint: "⌘T", chevron: true) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("New session")
        } else {
            Button { actions.onNewSession(actions.agents.first ?? .claude) } label: { HelmButtonLabel("New session", systemImage: "plus", hint: "⌘T") }
                .buttonStyle(.plain).accessibilityLabel("New session")
        }
    }
}
