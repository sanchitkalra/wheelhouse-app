import SwiftUI
import WheelhouseCore

public struct KeyHint: View {
    @Environment(\.wheelhouseTheme) private var t
    let keys: String
    public init(_ keys: String) { self.keys = keys }
    public var body: some View {
        Text(keys).font(Fonts.mono(10.5)).foregroundStyle(t.muted.color)
            .padding(.horizontal, 5).frame(height: 16)
            .background(RoundedRectangle(cornerRadius: Metrics.radiusChip).stroke(t.border.color, lineWidth: Metrics.hairline))
            .accessibilityLabel("Shortcut \(keys)")
    }
}

public struct Chip: View {
    @Environment(\.wheelhouseTheme) private var t
    let text: String, mono: Bool
    public init(_ text: String, mono: Bool = false) { self.text = text; self.mono = mono }
    public var body: some View {
        Text(text).font(mono ? Fonts.mono(10) : Fonts.uiSmall).foregroundStyle(t.secondary.color).lineLimit(1)
            .padding(.horizontal, 5).frame(height: 16)
            .background(RoundedRectangle(cornerRadius: Metrics.radiusChip).fill(t.hover.color))
    }
}

public extension AgentID {
    var chipText: String { switch self { case .claude: "CC"; case .codex: "CX"; case .pi: "Pi"; case .other: "··" } }
    var displayName: String { switch self { case .claude: "Claude Code"; case .codex: "Codex"; case .pi: "Pi"; case .other: "Agent" } }
}

public struct AgentChip: View {
    let agent: AgentID
    public init(_ agent: AgentID) { self.agent = agent }
    public var body: some View { Chip(agent.chipText, mono: true).accessibilityLabel(agent.displayName) }
}

public struct RepoChip: View {
    let name: String
    public init(_ name: String) { self.name = name }
    public var body: some View { Chip(name).accessibilityLabel("Repository \(name)") }
}
