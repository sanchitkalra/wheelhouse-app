import SwiftUI
import WheelhouseCore

/// Static gallery of every component driven by `SidebarSnapshot.sample` (snapshot tests + Debug previews).
public struct ComponentSheet: View {
    public static let size = CGSize(width: 760, height: 760)
    @Environment(\.wheelhouseTheme) private var t
    let snap: SidebarSnapshot, now: Int
    public init(now: Int = 1_800_000_000) { self.now = now; self.snap = .sample(now: now) }
    public var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                sidebar.frame(width: Metrics.sidebar).background(t.chrome.color)
                rail.frame(width: Metrics.rail).background(t.bg.color)
                misc.frame(maxWidth: .infinity, alignment: .topLeading)
            }
            Spacer(minLength: 0)
            StatusBarView(StatusBarInfo(repo: "payments-service", branch: "kyc-retry-backoff", ahead: 2, agent: .claude, model: "opus",
                                        sessionTitle: "Implement retry", state: .waiting, stateText: "permission", tokens: "48.2k tokens", cost: "$0.61"))
        }
    }
    private var sidebar: some View {
        VStack(spacing: 8) {
            NeedsYouStrip(snap.needsYou, now: now)
            SegmentedTabs([.init(id: "p", title: "Projects", count: snap.liveCount, systemImage: "square.stack.3d.up"),
                           .init(id: "t", title: "Todos", count: snap.todos.count, systemImage: "checkmark.square"),
                           .init(id: "w", title: "Watchers", count: snap.watcherCount, systemImage: "eye")], selection: .constant("p"))
            VStack(spacing: 0) {
                ForEach(snap.groups) { g in
                    RepoHeaderView(name: g.repo.name, liveCount: g.live.count, isExpanded: .constant(true))
                    ForEach(g.live) { ProjectRowView($0, isSelected: $0.id == "p-kyc", now: now) }
                    ArchiveRow(count: g.archivedCount)
                }
            }
            Spacer(minLength: 0)
            HStack { ActionRow("New project", systemImage: "plus", hint: "⌘N"); Spacer(); ActionRow("Manager", systemImage: "gearshape") }
        }
        .padding(8)
    }
    private var rail: some View {
        VStack(spacing: 4) {
            StateGlyph(.waiting, size: 14).padding(.vertical, 6)
            ForEach(snap.groups) { g in
                RailRepoLabel(g.shortLabel)
                ForEach(g.live) { RailBadge(name: $0.project.name, state: $0.state, isSelected: $0.id == "p-kyc") }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }
    private var misc: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                ForEach(SessionState.allCases, id: \.self) { s in HStack(spacing: 4) { StateGlyph(s, size: 12); Text(s.spokenLabel).font(Fonts.uiSmall) } }
            }
            HStack(spacing: 6) { AgentChip(.claude); AgentChip(.codex); AgentChip(.pi); RepoChip("payments-service"); KeyHint("⌘K"); KeyHint("⌘↩") }
            VStack(spacing: 0) {
                ForEach(snap.todos.prefix(3)) { TodoRowView($0, repoName: snap.todoRepoNames[$0.repoId ?? ""], now: now) }
                ActionRow("Add todo", systemImage: "plus")
            }.frame(width: 360)
            Text("Mono: create table kyc_callback_attempts (").font(Fonts.mono).foregroundStyle(t.text.color)
            EmptyState(title: "No watchers yet", message: "Scheduled and event-driven agents will show up here.", systemImage: "eye")
                .frame(width: 280).background(RoundedRectangle(cornerRadius: Metrics.radiusPanel).stroke(t.border.color))
        }
        .padding(16)
    }
}
