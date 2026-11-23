import SwiftUI
import HelmCore
import HelmUI

/// Centre area: tab strip, split panes, terminal dock. Data comes from `ShellModel` (or `sessions`), intents leave via `actions`.
struct CenterView: View {
    @Environment(\.helmTheme) private var t
    @Bindable var model: ShellModel
    let fixtureContent: Bool
    var sessions: [PaneSession]?
    var actions = CenterActions()
    /// Shell tabs per project: shell surfaces are keyed `dock:<projectId>:<shellId>`, so each project keeps its own list.
    @State private var docks: [String: DockState] = [:]

    init(model: ShellModel, fixtureContent: Bool, sessions: [PaneSession]? = nil, actions: CenterActions = CenterActions()) {
        self.model = model; self.fixtureContent = fixtureContent; self.sessions = sessions; self.actions = actions
    }
    private var dockKey: String { model.selectedProjectID ?? "" }
    private var dock: DockState {
        get { docks[dockKey] ?? (fixtureContent ? DockState(tabs: [DockTab(id: "zsh", title: "zsh"), DockTab(id: "gradle", title: "gradle")]) : DockState()) }
        nonmutating set { docks[dockKey] = newValue }
    }
    private var dockBinding: Binding<DockState> { Binding(get: { dock }, set: { dock = $0 }) }

    private var all: [PaneSession] {
        var list = sessions ?? model.sessions.map(\.pane)
        if fixtureContent {   // canvas sample: branch label + a subagent pane (never a tab)
            if let i = list.firstIndex(where: { $0.id == "s1" }) { list[i].branch = "main" }
            list.append(PaneSession(id: "sub1", agent: .claude, title: "Explore CUB error codes", state: .working, parentSessionId: "s1"))
        }
        return list
    }

    var body: some View {
        VStack(spacing: 0) {
            tabStrip
            if model.hooksBannerVisible { HooksBanner { model.hooksSheetOpen = true } }
            GeometryReader { geo in
                VStack(spacing: 0) {
                    SplitView(layout: $model.center, sessions: all, fixtureContent: fixtureContent, actions: actions)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    DockView(dock: dockBinding, open: model.layout.dockOpen, path: dockPath, fixtureContent: fixtureContent, actions: shellActions,
                             onToggle: { model.toggleDock() })
                        .frame(height: model.layout.dockOpen ? geo.size.height * 0.3 : DockHeader.height)
                        .accessibilityIdentifier("dock")
                }
            }
        }
        .background(t.terminal.color)
        .onChange(of: model.center.selected) { _, new in if model.selectedTab != new { model.select(tab: new) } }
        .onChange(of: model.center.focusedPane) { _, _ in model.focusSelectedTerminal() }
        .onChange(of: model.layout.dockOpen) { _, open in if open { ensureShell() } }
        .onChange(of: model.selectedProjectID) { _, _ in if model.layout.dockOpen { ensureShell() } }
        .onAppear { if model.layout.dockOpen { ensureShell() } }
        .onChange(of: model.dockCommand) { _, c in runDock(c.kind) }
        .onChange(of: model.dockFocusTick) { _, _ in
            ensureShell()
            Task { @MainActor in   // the shell's view may not exist until the dock has laid out
                try? await Task.sleep(for: .milliseconds(120))
                if let id = dock.selected { actions.focusShell(id) }
            }
        }
    }

    /// Dock cwd = the selected project's worktree (fixture: the canvas path).
    private var dockPath: String? {
        fixtureContent ? "~/code/payments-service-kyc-retry" : model.selectedCwd
    }
    private func runDock(_ k: ShellModel.DockCommand.Kind) {
        switch k {
        case .close:
            guard let id = dock.selected else { return }
            dock.close(id); actions.onCloseShell(id)
            if dock.selected == nil { model.focusSelectedTerminal() } else { focusDockShell() }
        case .new: dock.add(); focusDockShell()
        case .reopen: dock.reopen(); focusDockShell()
        case .select(let n): if dock.tabs.indices.contains(n - 1) { dock.selected = dock.tabs[n - 1].id; focusDockShell() }
        }
    }
    private func focusDockShell() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            if let id = dock.selected { actions.focusShell(id) }
        }
    }
    private func ensureShell() { if !fixtureContent && dock.tabs.isEmpty { dock.add() } }
    private var shellActions: CenterActions {
        var a = actions
        a.onNewShell = { dock.add(); actions.onNewShell(); focusDockShell() }
        return a
    }

    private var tabStrip: some View {
        HStack(spacing: 0) {
            tab(.project, label: "Project") { Image(systemName: "square.stack.3d.up").font(Fonts.icon(11)); Text("Project") }
            ForEach(model.viewedArchivedID != nil ? [] : all.filter { !$0.isSubagent && model.center.tabs.contains(.session($0.id)) }) { s in
                tab(.session(s.id), label: "\(s.agent.displayName) \(s.title), \(s.state.spokenLabel)\(s.bypass ? ", bypass permissions" : "")") {
                    AgentChip(s.agent); Text(s.title); StateGlyph(s.state)
                    if s.bypass { Image(systemName: "exclamationmark.shield").font(Fonts.icon(10)).foregroundStyle(t.error.color).help("Started with permissions bypassed") }
                }
            }
            if model.viewedArchivedID == nil { newSessionMenu }
            Spacer(minLength: 0)
        }
        .frame(height: Metrics.tabs).background(t.chrome.color)
        .overlay(alignment: .bottom) { Rectangle().fill(t.border.color).frame(height: Metrics.hairline) }
    }

    private var plusLabel: some View {
        HStack(spacing: 6) { Image(systemName: "plus").font(Fonts.icon(11)); KeyHint("⌘T") }
            .foregroundStyle(t.muted.color).padding(.horizontal, 12).frame(height: Metrics.tabs)
    }

    @ViewBuilder private var newSessionMenu: some View {
        if fixtureContent { plusLabel }   // ImageRenderer cannot draw AppKit-backed Menu
        else { menu }
    }

    private var menu: some View {   // the picker, not a menu: it lists installed agents and the bypass choice
        Button { actions.onOpenPicker() } label: { plusLabel }
            .buttonStyle(.plain).help("New session  ⌘T").accessibilityLabel("New session")
    }

    private func tab<C: View>(_ id: CenterTab, label: String, @ViewBuilder _ content: () -> C) -> some View {
        let on = model.center.selected == id
        let closable = id != .project
        return Button { model.select(tab: id) } label: {
            HStack(spacing: 7) { content() }
                .foregroundStyle((on ? t.text : t.secondary).color).lineLimit(1)
                .padding(.leading, 12).padding(.trailing, closable ? 28 : 12).frame(height: Metrics.tabs)
                .background(on ? t.terminal.color : .clear)
                .overlay(alignment: .trailing) { Rectangle().fill(t.border.color).frame(width: Metrics.hairline) }
        }
        .buttonStyle(.plain).accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
        .overlay(alignment: .trailing) {
            if closable { CloseButton(label: "Close \(label.split(separator: ",").first.map(String.init) ?? "tab")") { actions.onCloseTab(id); model.center.closeTab(id) }.padding(.trailing, 8) }
        }
        .contextMenu { if id != .project { Button("Close tab") { actions.onCloseTab(id); model.center.closeTab(id) } } }
    }
}
