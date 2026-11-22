import SwiftUI
import HelmCore
import HelmUI

struct CenterView: View {
    @Environment(\.helmTheme) private var t
    @Bindable var model: ShellModel
    let fixtureContent: Bool
    var body: some View {
        VStack(spacing: 0) {
            tabStrip
            GeometryReader { geo in
                VStack(spacing: 0) {
                    body(of: model.selectedTab).frame(maxWidth: .infinity, maxHeight: .infinity)
                    dock(height: geo.size.height * 0.3)
                }
            }
        }
        .background(t.terminal.color)
    }

    private var tabStrip: some View {
        HStack(spacing: 0) {
            tab(.project, label: "Project") { Image(systemName: "square.stack.3d.up").font(Fonts.icon(11)); Text("Project") }
            ForEach(model.sessions) { s in
                tab(.session(s.id), label: "\(s.agent.displayName) \(s.title), \(s.state.spokenLabel)") {
                    AgentChip(s.agent); Text(s.title); StateGlyph(s.state)
                }
            }
            Button { model.newSession() } label: {
                HStack(spacing: 6) { Image(systemName: "plus").font(Fonts.icon(11)); KeyHint("⌘T") }
                    .foregroundStyle(t.muted.color).padding(.horizontal, 12).frame(height: Metrics.tabs)
            }
            .buttonStyle(.plain).help("New session  ⌘T").accessibilityLabel("New session")
            Spacer(minLength: 0)
        }
        .frame(height: Metrics.tabs).background(t.chrome.color)
        .overlay(alignment: .bottom) { Rectangle().fill(t.border.color).frame(height: Metrics.hairline) }
    }

    private func tab<C: View>(_ id: CenterTab, label: String, @ViewBuilder _ content: () -> C) -> some View {
        let on = model.selectedTab == id
        return Button { model.select(tab: id) } label: {
            HStack(spacing: 7) { content() }
                .foregroundStyle((on ? t.text : t.secondary).color).lineLimit(1)
                .padding(.horizontal, 12).frame(height: Metrics.tabs)
                .background(on ? t.terminal.color : .clear)
                .overlay(alignment: .trailing) { Rectangle().fill(t.border.color).frame(width: Metrics.hairline) }
        }
        .buttonStyle(.plain).accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func body(of tab: CenterTab) -> some View {
        if fixtureContent { TranscriptFixture() }
        else {   // terminal-coloured placeholder until M3 embeds HelmTerminal
            Text(tab == .project ? "Project view (M4)" : "Terminal session (M3)")
                .font(Fonts.mono).foregroundStyle(t.muted.color)
        }
    }

    /// Fixture path for snapshots; live shows the selected project's real worktree, if any.
    private var dockPath: String? {
        fixtureContent ? "~/code/payments-service-kyc-retry" : model.selectedProject?.row.project.worktreePath
    }

    private func dock(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            if model.layout.dockOpen {
                Text(fixtureContent ? "zsh" : "No terminal session").font(Fonts.mono).foregroundStyle(t.muted.color).padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(t.terminal.color)
            }
            Button { model.toggleDock() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "terminal").font(Fonts.icon(11))
                    Text("Terminal").foregroundStyle(t.secondary.color)
                    if let path = dockPath { Text(path).font(Fonts.mono(11)) }
                    Spacer(minLength: 0)
                    KeyHint("⌘J")
                }
                .font(Fonts.ui).foregroundStyle(t.muted.color).padding(.horizontal, 12).frame(height: Metrics.paneLabel + 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Toggle terminal dock  ⌘J").accessibilityLabel("Terminal dock")
            .accessibilityValue(model.layout.dockOpen ? "open" : "closed")
        }
        .frame(height: model.layout.dockOpen ? height : Metrics.paneLabel + 2)
        .background(t.chrome.color)
        .overlay(alignment: .top) { Rectangle().fill(t.border.color).frame(height: Metrics.hairline) }
    }
}
