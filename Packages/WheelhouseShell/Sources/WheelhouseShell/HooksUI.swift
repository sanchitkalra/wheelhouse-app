import SwiftUI
import AppKit
import WheelhouseAgents
import WheelhouseUI

/// Hook setup: Wheelhouse never writes agent config; the user pastes this snippet themselves.
struct HooksSheet: View {
    @Environment(\.wheelhouseTheme) private var t
    let manager: SessionManager?
    let onClose: () -> Void
    @State private var verify = Verify.idle
    enum Verify: Equatable { case idle, waiting, ok, timeout }

    private var snippet: String { ClaudeCodeAdapter().hookSnippet(wheelhouseHookPath: Helpers.path("wheelhouse-hook")) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            BeaconMark(size: 36)
            Text("Set up Claude Code hooks").font(Fonts.uiMedium).foregroundStyle(t.text.color)
            Text("Add this to ~/.claude/settings.json to install it globally (any editor or orchestrator can then pick these sessions up), or to a project's .claude/settings.json. Wheelhouse never edits it for you.")
                .font(Fonts.ui).foregroundStyle(t.secondary.color).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(snippet).font(Fonts.mono).foregroundStyle(t.text.color).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
            .frame(height: 240).background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(t.terminal.color))
            .overlay(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(t.border.color, lineWidth: Metrics.hairline))
            HStack(spacing: 10) {
                Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(snippet, forType: .string) }
                    .help("Copy the hooks JSON").accessibilityLabel("Copy hooks snippet")
                Button("Verify") { verify = .waiting }
                    .disabled(manager == nil || verify == .waiting).help("Wait up to 60 seconds for the first hook event from any session")
                    .accessibilityLabel("Verify hooks")
                Text(status).font(Fonts.ui).foregroundStyle((verify == .ok ? t.text : t.muted).color)
                Spacer()
                Button("Done", action: onClose).keyboardShortcut(.defaultAction).help("Close").accessibilityLabel("Close hooks setup")
            }
        }
        .padding(20).frame(width: 560).background(t.panel.color)
        .task(id: verify) { if verify == .waiting { await wait() } }
    }
    private var status: String {
        switch verify {
        case .idle: ""
        case .waiting: "Waiting for a hook event… start or use a session"
        case .ok: "✓ Hook event received"
        case .timeout: "No hook event in 60 s"
        }
    }
    private func wait() async {
        guard let m = manager else { return }
        let baseline = m.hookEvents
        for _ in 0..<120 {
            if m.hookEvents > baseline { verify = .ok; return }
            try? await Task.sleep(for: .milliseconds(500))
            if Task.isCancelled { return }
        }
        verify = .timeout
    }
}

/// Shown in the centre pane when a Claude session got no hook event shortly after launch.
struct HooksBanner: View {
    @Environment(\.wheelhouseTheme) private var t
    let onSetup: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(Fonts.icon(11))
            Text("Hooks not detected").font(Fonts.ui)
            Button("Set up hooks", action: onSetup).buttonStyle(.plain).font(Fonts.uiMedium).underline()
                .help("Show the hooks snippet").accessibilityLabel("Set up hooks")
            Spacer(minLength: 0)
        }
        .foregroundStyle(t.accentFg.color).padding(.horizontal, 12).frame(height: 28)
        .background(t.accentBg.color)
        .overlay(alignment: .bottom) { Rectangle().fill(t.accentLine.color).frame(height: Metrics.hairline) }
        .accessibilityElement(children: .contain)
    }
}
