import SwiftUI
import WheelhouseCore

/// Collapsed-sidebar project badge: 2-letter initials with a small state-glyph overlay.
public struct RailBadge: View {
    @Environment(\.wheelhouseTheme) private var t
    let name: String, state: SessionState, isSelected: Bool, action: () -> Void
    public init(name: String, state: SessionState, isSelected: Bool = false, action: @escaping () -> Void = {}) {
        self.name = name; self.state = state; self.isSelected = isSelected; self.action = action
    }
    /// "Bio-KYC retry flow" -> "BK"; "Settlement" -> "Se".
    nonisolated public static func initials(_ name: String) -> String {
        let words = name.split { !$0.isLetter && !$0.isNumber }
        if words.count >= 2, let a = words[0].first, let b = words[1].first { return String([a, b]).uppercased() }
        return String(name.filter { $0.isLetter || $0.isNumber }.prefix(2)).capitalized
    }
    public var body: some View {
        Button(action: action) {
            Text(Self.initials(name)).font(Fonts.uiSmall.weight(.medium)).foregroundStyle(t.text.color)
                .frame(width: 30, height: 26)
                .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill((isSelected ? t.selected : t.hover).color))
                .overlay(alignment: .topTrailing) {
                    StateGlyph(state, size: 9).padding(1).background(Circle().fill(t.chrome.color)).offset(x: 4, y: -4)
                }
                .frame(width: 36, height: 30)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(state.spokenLabel)")
    }
}

public struct RailRepoLabel: View {
    @Environment(\.wheelhouseTheme) private var t
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        VStack(spacing: 3) {
            Rectangle().fill(t.border.color).frame(width: 20, height: Metrics.hairline)
            Text(text).font(Fonts.mono(9)).foregroundStyle(t.muted.color)
        }
        .accessibilityLabel("Repository \(text)")
    }
}

public struct StatusBarInfo: Sendable, Equatable {
    public var repo: String?, branch: String?, ahead: Int, agent: AgentID?, model: String?
    public var sessionTitle: String?, state: SessionState?, stateText: String?, tokens: String?, cost: String?
    public init(repo: String? = nil, branch: String? = nil, ahead: Int = 0, agent: AgentID? = nil, model: String? = nil,
                sessionTitle: String? = nil, state: SessionState? = nil, stateText: String? = nil, tokens: String? = nil, cost: String? = nil) {
        self.repo = repo; self.branch = branch; self.ahead = ahead; self.agent = agent; self.model = model
        self.sessionTitle = sessionTitle; self.state = state; self.stateText = stateText; self.tokens = tokens; self.cost = cost
    }
}

/// repo · branch ↑n · agent·model · session·state ........ tokens·cost (muted; no Needs-you item).
public struct StatusBarView: View {
    @Environment(\.wheelhouseTheme) private var t
    let info: StatusBarInfo
    public init(_ info: StatusBarInfo) { self.info = info }
    public var body: some View {
        HStack(spacing: 14) {
            if let r = info.repo { item("folder", r) }
            if let b = info.branch { item("arrow.triangle.branch", b + (info.ahead > 0 ? " ↑\(info.ahead)" : "")) }
            if let a = info.agent { item(nil, a.displayName + (info.model.map { " · \($0)" } ?? ""), chip: a.chipText) }
            if let s = info.sessionTitle, let st = info.state {
                HStack(spacing: 5) { StateGlyph(st, size: 9); Text(s + (info.stateText.map { " · \($0)" } ?? "")).foregroundStyle(st == .waiting ? t.accentFg.color : t.muted.color) }
            }
            Spacer(minLength: 8)
            if let k = info.tokens { Text(k + (info.cost.map { " · \($0)" } ?? "")) }
        }
        .font(Fonts.uiSmall).foregroundStyle(t.muted.color).lineLimit(1)
        .padding(.horizontal, 10).frame(height: Metrics.statusBar)
        .background(t.chrome.color)
        .overlay(alignment: .top) { Rectangle().fill(t.border.color).frame(height: Metrics.hairline) }
    }
    private func item(_ icon: String?, _ text: String, chip: String? = nil) -> some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(Fonts.icon(10)) }
            if let chip { Chip(chip, mono: true) }
            Text(text)
        }
    }
}
