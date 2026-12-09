import SwiftUI
import WheelhouseCore
import WheelhouseUI

struct SidebarView: View {
    @Environment(\.wheelhouseTheme) private var t
    @Bindable var model: ShellModel
    var scrolls = true   // ImageRenderer cannot draw ScrollView content; snapshots pass false
    var body: some View {
        let s = model.snapshot
        VStack(spacing: 8) {
            NeedsYouStrip(model.needsYouRows.map(\.stripItem), now: model.now) { model.select(projectID: $0.projectId) }
            SegmentedTabs([.init(id: "projects", title: "Projects", count: s.liveCount, systemImage: "square.stack.3d.up"),
                           .init(id: "todos", title: "Todos", count: s.openTodoCount, systemImage: "checkmark.square"),
                           .init(id: "watchers", title: "Watchers", count: s.watcherCount, systemImage: "eye")],
                          selection: $model.section)
            if scrolls { ScrollView { list.frame(maxWidth: .infinity).padding(.horizontal, -1) }.scrollIndicators(.never) }
            else { list.frame(maxWidth: .infinity).padding(.horizontal, -1); Spacer(minLength: 0) }
            Rectangle().fill(t.border.color).frame(height: Metrics.hairline).padding(.horizontal, -8)
            ActionRow("New project", systemImage: "plus", hint: "⌘N") { model.newProject() }
                .frame(maxWidth: .infinity, alignment: .leading)   // Manager is hidden in v1
        }
        .padding(8).background(t.chrome.color)
    }

    @ViewBuilder private var list: some View {
        switch model.section {
        case "todos": todos
        case "watchers":
            EmptyState(title: "No watchers yet", message: "Scheduled and event-driven agents will show up here.", systemImage: "eye").padding(.top, 24)
        default: projects
        }
    }
    @ViewBuilder private var projects: some View {
        if model.snapshot.groups.isEmpty {
            EmptyState(title: "No projects yet", message: "Create one with New project ⌘N.", systemImage: "square.stack.3d.up").padding(.top, 24)
        }
        VStack(spacing: 0) {
            ForEach(model.snapshot.groups) { g in
                RepoHeaderView(name: g.repo.name, liveCount: g.projectCount, onNewThrowaway: { model.openThrowawayPicker(repoID: g.repo.id) }, isExpanded: expanded(g.id))
                if !model.collapsedRepos.contains(g.id) {
                    ForEach(g.live) { r in
                        ProjectRowView(r, isSelected: r.id == model.selectedProjectID, now: model.now, onArchive: { model.archiveProject(id: r.id) },
                                       onNewThrowaway: { model.openThrowawayPicker(repoID: g.repo.id) }) { model.select(projectID: r.id) }
                    }
                    ArchiveRow(count: g.archivedCount) { model.openArchiveView(repoID: g.id) }
                }
            }
        }
    }
    private var todos: some View { TodoListView(model: model) }
    private func expanded(_ id: String) -> Binding<Bool> {
        Binding(get: { !model.collapsedRepos.contains(id) },
                set: { if $0 { model.collapsedRepos.remove(id) } else { model.collapsedRepos.insert(id) } })
    }
}

/// 48px collapsed sidebar.
struct RailView: View {
    @Environment(\.wheelhouseTheme) private var t
    @Bindable var model: ShellModel
    var body: some View {
        VStack(spacing: 4) {
            let n = model.snapshot.needsYou.count
            Button { model.jumpToNextNeedsYou() } label: {
                StateGlyph(.waiting, size: 14).frame(width: 32, height: 28)
                    .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(t.accentBg.color))
                    .overlay(alignment: .topTrailing) {
                        if n > 0 { Text("\(n)").font(Fonts.mono(9, medium: true)).foregroundStyle(t.accentFg.color).padding(.horizontal, 3).background(Capsule().fill(t.accentLine.color)).offset(x: 4, y: -4) }
                    }
            }
            .buttonStyle(.plain).help("Next needs-you  ⌘U").accessibilityLabel("Needs you, \(n)")
            ForEach([("projects", "square.stack.3d.up", "Projects"), ("todos", "checkmark.square", "Todos"), ("watchers", "eye", "Watchers")], id: \.0) { id, icon, label in
                ShellIconButton(icon, label: label, active: model.section == id) { model.section = id; model.layout.sidebarCollapsed = false }
            }
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(model.snapshot.groups) { g in
                        RailRepoLabel(g.shortLabel)
                        ForEach(g.live) { r in
                            RailBadge(name: r.project.isThrowaway ? "\(Throwaway.displayName) · \(g.repo.name)" : r.project.name, state: r.state, isSelected: r.id == model.selectedProjectID) { model.select(projectID: r.id) }
                        }
                    }
                }
            }.scrollIndicators(.never)
            ShellIconButton("sidebar.left", label: "Expand sidebar", help: "Expand sidebar  ⌘B") { model.toggleSidebar() }
        }
        .padding(.vertical, 8).frame(width: Metrics.rail).background(t.chrome.color)
    }
}
