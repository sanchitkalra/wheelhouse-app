import SwiftUI
import WheelhouseCore
import WheelhouseAgents
import WheelhouseUI

/// New-session picker: installed agents, each startable normally or in bypass-permissions mode.
/// Keys: ↑↓ choose · ↩ start · ⌘↩ start in bypass · 1–9 start that agent · esc cancel.
struct AgentPickerSheet: View {
    @Environment(\.wheelhouseTheme) private var t
    let agents: [PickerAgent], looking: Bool, project: String?
    var throwawayNote: ThrowawayNote? = nil   // M-T: picker target is the repo's main checkout; informational, never blocks Start
    var firstPrompt: String? = nil   // "Run todo": shown as a one-line note; the session gets it as its first prompt
    let onChoose: (AgentID, Bool) -> Void, onCancel: () -> Void
    @State private var sel = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                BeaconMark(size: 22)
                Text(throwawayNote == nil ? "New session" : "New throwaway session").font(Fonts.uiMedium).foregroundStyle(t.text.color)
                if let project { Text(project).font(Fonts.ui).foregroundStyle(t.muted.color).lineLimit(1) }
            }.padding(.horizontal, 16).padding(.vertical, 12)
            Rectangle().fill(t.border.color).frame(height: Metrics.hairline)
            if let throwawayNote { ThrowawayChipRow(note: throwawayNote).padding(.horizontal, 16).padding(.top, 8) }
            if let firstPrompt {
                Text("First prompt: \(firstPrompt.split(whereSeparator: \.isWhitespace).joined(separator: " "))").font(Fonts.uiSmall).foregroundStyle(t.secondary.color)
                    .lineLimit(1).truncationMode(.tail).padding(.horizontal, 16).padding(.top, 8).accessibilityLabel("First prompt: \(firstPrompt)")
            }
            if agents.isEmpty {
                Text(looking ? "Looking for installed agents…" : "No agents found. Install Claude Code, Codex or Pi and make sure it is on your shell's PATH.")
                    .font(Fonts.ui).foregroundStyle(t.muted.color).padding(16)
            } else {
                VStack(spacing: 2) { ForEach(Array(agents.enumerated()), id: \.element.id) { i, a in row(i, a) } }.padding(8)
            }
            Rectangle().fill(t.border.color).frame(height: Metrics.hairline)
            HStack(spacing: 12) {
                hint("↑↓", "choose"); hint("↩", "start"); hint("⌘↩", "bypass permissions"); hint("esc", "cancel")
                Spacer()
            }.padding(.horizontal, 16).frame(height: 30)
        }
        .frame(width: 460).background(t.panel.color).accessibilityIdentifier("agentPicker")
        .focusable().focused($focused).focusEffectDisabled().onAppear { focused = true }
        .onKeyPress(.upArrow) { sel = max(0, sel - 1); return .handled }
        .onKeyPress(.downArrow) { sel = min(max(agents.count - 1, 0), sel + 1); return .handled }
        .onKeyPress(keys: [.return]) { p in choose(sel, bypass: p.modifiers.contains(.command)); return .handled }
        .onKeyPress(.escape) { onCancel(); return .handled }
        .onKeyPress(characters: .decimalDigits) { p in
            guard let n = Int(p.characters), (1...9).contains(n), n <= agents.count else { return .ignored }
            choose(n - 1, bypass: false); return .handled
        }
    }

    private func choose(_ i: Int, bypass: Bool) {
        guard agents.indices.contains(i) else { return }
        if bypass && !agents[i].supportsBypass { return }   // no bypass for this agent: never silently start normally
        onChoose(agents[i].id, bypass)
    }

    private func row(_ i: Int, _ a: PickerAgent) -> some View {
        let on = i == sel
        return HStack(spacing: 10) {
            Text("\(i + 1)").font(Fonts.mono(11)).foregroundStyle(t.muted.color).frame(width: 12)
            AgentChip(a.id)
            VStack(alignment: .leading, spacing: 1) {
                Text(a.name).font(Fonts.ui).foregroundStyle(t.text.color)
                Text(a.path).font(Fonts.mono(11)).foregroundStyle(t.muted.color).lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 8)
            if a.supportsBypass {
                Button { choose(i, bypass: true) } label: {
                    HStack(spacing: 4) { Image(systemName: "exclamationmark.shield").font(Fonts.icon(11)); Text("Bypass") }
                        .font(Fonts.ui).foregroundStyle(t.error.color).padding(.horizontal, 8).frame(height: 24)
                        .overlay(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(t.error.color.opacity(0.5), lineWidth: Metrics.hairline))
                }
                .buttonStyle(.plain).help("\(a.name) with permissions bypassed. \(a.bypassNote).  ⌘↩")
                .accessibilityLabel("Start \(a.name) with bypass permissions. \(a.bypassNote). Shortcut command return")
            }
            Button { choose(i, bypass: false) } label: {
                Text("Start").font(Fonts.ui).foregroundStyle(t.text.color).padding(.horizontal, 10).frame(height: 24)
                    .overlay(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(t.borderStrong.color, lineWidth: Metrics.hairline))
            }
            .buttonStyle(.plain).help("Start \(a.name)  ↩").accessibilityLabel("Start \(a.name)")
        }
        .padding(.horizontal, 8).frame(height: 44)
        .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(on ? t.selected.color : .clear))
        .contentShape(Rectangle()).onTapGesture { sel = i }
        .accessibilityElement(children: .contain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func hint(_ k: String, _ label: String) -> some View {
        HStack(spacing: 5) { KeyHint(k); Text(label).font(Fonts.uiSmall).foregroundStyle(t.muted.color) }
    }
}
