import SwiftUI
import WheelhouseCore
import WheelhouseUI

/// One session as the centre area sees it (data only; B2 maps real sessions to this).
struct PaneSession: Identifiable, Equatable {
    enum Run: Equatable { case running, notRunning, ended }
    var id: String, agent: AgentID, title: String, state: SessionState
    var branch: String?, parentSessionId: String?, run: Run = .running
    var bypass = false   // started in bypass-permissions mode
    var isSubagent: Bool { parentSessionId != nil }
}

extension StaticSession {
    var pane: PaneSession { PaneSession(id: id, agent: agent, title: title, state: state) }
}

/// Callbacks and terminal-view builders the centre area needs. Views never talk to sessions/ghostty directly:
/// the app injects `terminal` (a view hosting a WheelhouseTerminal surface) and receives intents back.
struct CenterActions {
    var terminal: @MainActor (_ sessionID: String) -> AnyView = { _ in AnyView(EmptyView()) }
    var dockTerminal: @MainActor (_ shellID: String, _ cwd: String?) -> AnyView = { _, _ in AnyView(EmptyView()) }
    var agents: [AgentID] = [.claude]
    var onNewSession: (@MainActor (AgentID) -> Void)?
    var onOpenPicker: @MainActor () -> Void = {}
    var onResume: @MainActor (String) -> Void = { _ in }
    var onCloseTab: @MainActor (CenterTab) -> Void = { _ in }
    var onNewShell: () -> Void = {}
    var onCloseShell: (String) -> Void = { _ in }
    var focusShell: @MainActor (String) -> Void = { _ in }
    var onDockEmpty: @MainActor () -> Void = {}   // last shell closed: focus returns to the agent
    var approvalBar: @MainActor (_ sessionID: String) -> AnyView = { _ in AnyView(EmptyView()) }   // M5: overlay at the top of a running session's terminal
    var projectView: @MainActor () -> AnyView = { AnyView(PanePlaceholder(text: "Project", onResume: nil)) }
}

/// 26px label above a pane: agent chip, title, branch / `subagent`, state, shortcut hint.
struct PaneLabelHeader: View {
    @Environment(\.wheelhouseTheme) private var t
    let session: PaneSession?, hint: String?, focused: Bool
    var body: some View {
        HStack(spacing: 8) {
            if let s = session {
                AgentChip(s.agent)
                Text(s.title).font(Fonts.ui).foregroundStyle((focused ? t.text : t.secondary).color).lineLimit(1)
                if s.isSubagent { Text("subagent").font(Fonts.mono(11)).foregroundStyle(t.muted.color) }
                else if let b = s.branch { Text(b).font(Fonts.mono(11)).foregroundStyle(t.muted.color).lineLimit(1) }
                StateGlyph(s.state)
            } else {
                Text("Project").font(Fonts.ui).foregroundStyle((focused ? t.text : t.secondary).color)
            }
            Spacer(minLength: 0)
            if let hint { KeyHint(hint) }
        }
        .padding(.horizontal, 12).frame(height: Metrics.paneLabel)
        .background(t.terminal.color)
        .overlay(alignment: .bottom) { Rectangle().fill(t.border.color).frame(height: Metrics.hairline) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(session.map { "\($0.agent.displayName) \($0.title)\($0.isSubagent ? ", subagent" : ""), \($0.state.spokenLabel)" } ?? "Project")
    }
}

/// "Not running" / "Session ended" placeholder; never a blank pane.
struct PanePlaceholder: View {
    @Environment(\.wheelhouseTheme) private var t
    let text: String, onResume: (() -> Void)?
    var body: some View {
        VStack(spacing: 10) {
            Text(text).font(Fonts.mono).foregroundStyle(t.muted.color)
            if let onResume {
                Button(action: onResume) {
                    HStack(spacing: 6) { Text("Resume"); Image(systemName: "return").font(Fonts.icon(11)) }
                        .font(Fonts.ui).foregroundStyle(t.text.color).padding(.horizontal, 12).frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(t.borderStrong.color, lineWidth: Metrics.hairline))
                }
                .buttonStyle(.plain).help("Resume this session").accessibilityLabel("Resume session")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(t.terminal.color)
    }
}

/// Label header + body for one pane.
struct PaneView: View {
    @Environment(\.wheelhouseTheme) private var t
    let tab: CenterTab, session: PaneSession?, hint: String?, focused: Bool, showsHeader: Bool
    let fixtureContent: Bool, actions: CenterActions
    var body: some View {
        VStack(spacing: 0) {
            if showsHeader { PaneLabelHeader(session: session, hint: hint, focused: focused) }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) { approvalOverlay }   // overlay, not layout: the terminal is never resized
        }
        .background(t.terminal.color)
    }
    @ViewBuilder private var approvalOverlay: some View {
        if case .session(let id) = tab, session?.run == .running, !fixtureContent { actions.approvalBar(id).frame(maxHeight: 240) }   // ponytail: fixed cap, not 40% of the pane
    }
    @ViewBuilder private var content: some View {
        switch tab {
        case .project:
            actions.projectView()
        case .session(let id):
            switch session?.run {
            case .running:
                if fixtureContent { PaneFixtures.body(for: session) } else { actions.terminal(id) }
            case .ended: PanePlaceholder(text: "Session ended", onResume: { actions.onResume(id) })
            case .notRunning, nil: PanePlaceholder(text: "Not running", onResume: { actions.onResume(id) })
            }
        }
    }
}
