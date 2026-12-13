import SwiftUI
import WheelhouseUI

struct TitleBarView: View {
    @Environment(\.wheelhouseTheme) private var t
    let model: ShellModel
    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                Color.clear.frame(width: model.isFullScreen ? 0 : 70, height: 1)   // traffic lights (hidden in full screen)
                ShellIconButton("sidebar.left", label: "Toggle sidebar", help: "Toggle sidebar  ⌘B", active: !model.layout.sidebarCollapsed) { model.toggleSidebar() }
                breadcrumb
                Spacer(minLength: 0)
            }
            searchButton
            HStack(spacing: 2) {
                Spacer(minLength: 0)
                if model.updateAvailable { updateBadge }
                ShellIconButton("rectangle.bottomthird.inset.filled", label: "Toggle terminal dock", help: "Toggle terminal dock  ⌘J", active: model.layout.dockOpen) { model.toggleDock() }
                ShellIconButton("rectangle.split.2x1", label: "Split center pane", help: "Split center pane  ⌘\\") { model.splitCenter() }
                ShellIconButton("sidebar.right", label: "Toggle reader", help: "Toggle reader  ⌥⌘B", active: model.readerVisible) { model.toggleReader() }
            }.padding(.trailing, 10)
        }
        .frame(height: Metrics.titleBar).background(t.chrome.color)
        .background(WindowDragArea())   // only the title bar drags the window
        .overlay(alignment: .bottom) { Rectangle().fill(t.border.color).frame(height: Metrics.hairline) }
    }
    /// Text + icon, never colour alone; accent stays reserved for needs-you.
    private var updateBadge: some View {
        Button { model.updater?.checkForUpdates() } label: {
            HStack(spacing: 5) { Image(systemName: "arrow.down.circle").font(Fonts.icon(11)); Text(UpdateWarning.badgeLabel) }
                .font(Fonts.ui).foregroundStyle(t.secondary.color).padding(.horizontal, 8).frame(height: 22)
                .overlay(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(t.borderStrong.color, lineWidth: Metrics.hairline))
        }
        .buttonStyle(.plain).help("A new version of Wheelhouse is ready to install").accessibilityLabel(UpdateWarning.badgeLabel)
    }
    private var breadcrumb: some View {
        HStack(spacing: 6) {
            if let p = model.shownProject {
                Image(systemName: "arrow.triangle.branch").font(Fonts.icon(11)).foregroundStyle(t.muted.color)
                Text(p.repo.name).foregroundStyle(t.secondary.color)
                Text("/").foregroundStyle(t.muted.color)
                Text(p.project.name).font(Fonts.uiMedium).foregroundStyle(t.text.color)
            }
        }
        .lineLimit(1).frame(maxWidth: 360, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
    private var searchButton: some View {
        Button { model.openCommandBar() } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(Fonts.icon(11))
                Text("Jump or find")
                Spacer(minLength: 0)
                KeyHint("⌘K")
            }
            .font(Fonts.ui).foregroundStyle(t.muted.color).padding(.horizontal, 10)
            .frame(width: 344, height: 26)
            .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(t.bg.color))
            .overlay(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(t.border.color, lineWidth: Metrics.hairline))
        }
        .buttonStyle(.plain).help("Command bar  ⌘K").accessibilityLabel("Command bar")
    }
}
