import SwiftUI
import WheelhouseCore
import WheelhouseUI

/// Project tab (frame 8): header, optional health banner, timeline by day | todos + pull requests.
struct ProjectView: View {
    @Environment(\.wheelhouseTheme) private var t
    @Environment(\.wheelhouseFreezeMotion) private var staticRender   // ImageRenderer cannot draw ScrollView content
    let data: ProjectViewData, actions: ProjectActions

    private var banner: ProjectFormat.Banner? {
        guard !data.isArchived, let h = data.inspection?.status.health else { return nil }
        return ProjectFormat.banner(h, project: data.overview.project, repo: data.overview.repo, defaultBranch: data.defaultBranch)
    }
    private var isThrowaway: Bool { data.overview.project.isThrowaway }
    var body: some View {
        VStack(spacing: 0) {
            ProjectHeader(data: data, actions: actions, blocked: banner != nil)
            if isThrowaway && !data.isArchived {
                ThrowawayChipRow(note: ThrowawayNote(path: data.overview.repo.path, status: data.inspection?.status))
                    .padding(.horizontal, 32).padding(.bottom, 12)
            }
            if let banner { ProjectBanner(banner: banner, error: data.error, actions: actions) }
            Rectangle().fill(t.border.color).frame(height: Metrics.hairline)
            HStack(spacing: 0) {
                scrolling { ProjectTimeline(data: data, actions: actions, blocked: banner != nil) }
                if !isThrowaway {   // no Todos, no PRs for the main checkout
                    Rectangle().fill(t.border.color).frame(width: Metrics.hairline)
                    scrolling { ProjectSideColumn(data: data, actions: actions) }.frame(width: 320)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(t.terminal.color)
    }
    @ViewBuilder private func scrolling<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        if staticRender { c().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped() }
        else { ScrollView { c().frame(maxWidth: .infinity, alignment: .topLeading) } }
    }
}

/// No project selected: the beacon, a hint and a way in.
struct ProjectEmptyView: View {
    @Environment(\.wheelhouseTheme) private var t
    let onNewProject: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            BeaconMark(size: 48)
            Text("No projects yet").font(Fonts.uiMedium).foregroundStyle(t.secondary.color)
            Text("Create one with New project ⌘N.").font(Fonts.uiSmall).foregroundStyle(t.muted.color)
            Button(action: onNewProject) { WheelhouseButtonLabel("New project", systemImage: "plus", hint: "⌘N") }
                .buttonStyle(.plain).help("New project  ⌘N").accessibilityLabel("New project")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(t.terminal.color)
        .accessibilityElement(children: .contain)
    }
}

struct ProjectBanner: View {
    @Environment(\.wheelhouseTheme) private var t
    let banner: ProjectFormat.Banner, error: String?, actions: ProjectActions
    private var isRepoFix: Bool { banner.action.hasPrefix("Locate") }
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle").font(Fonts.icon(13)).foregroundStyle(t.error.color).padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(banner.title).font(Fonts.uiMedium).foregroundStyle(t.text.color)
                Text(banner.body).font(Fonts.uiSmall).foregroundStyle(t.secondary.color).fixedSize(horizontal: false, vertical: true)
                if let error { FieldError(error) }
            }
            Spacer(minLength: 12)
            Button { isRepoFix ? actions.onLocateRepo() : actions.onRecreateWorktree() } label: { WheelhouseButtonLabel(banner.action) }
                .buttonStyle(.plain).accessibilityLabel(banner.action)
        }
        .padding(.horizontal, 32).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
        .background(t.panel.color)
        .overlay(alignment: .top) { Rectangle().fill(t.error.color.opacity(0.5)).frame(height: Metrics.hairline) }
        .accessibilityElement(children: .contain)
    }
}
