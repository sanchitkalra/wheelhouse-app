import SwiftUI
import WheelhouseUI

/// Vertical divider between split panes: 1px line, wider drag target, adjustable for VoiceOver.
struct SplitDivider: View {
    @Environment(\.wheelhouseTheme) private var t
    @Binding var fraction: Double
    let total: CGFloat
    @State private var start: Double?
    var body: some View {
        Rectangle().fill(t.border.color).frame(width: Metrics.hairline)
            .padding(.horizontal, 2).contentShape(Rectangle())
            .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in
                    let s = start ?? fraction; start = s
                    fraction = min(max(s + Double(v.translation.width / max(total, 1)), CenterLayout.fractionRange.lowerBound), CenterLayout.fractionRange.upperBound)
                }
                .onEnded { _ in start = nil })
            .accessibilityElement().accessibilityLabel("Split divider").accessibilityValue("\(Int(fraction * 100)) percent")
            .accessibilityAdjustableAction { d in fraction += d == .increment ? 0.05 : -0.05 }
    }
}

/// 1 or 2 panes side by side. Clicking a pane focuses it.
struct SplitView: View {
    @Binding var layout: CenterLayout
    let sessions: [PaneSession], fixtureContent: Bool, actions: CenterActions
    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(Array(layout.panes.enumerated()), id: \.offset) { i, tab in
                    if i == 1 { SplitDivider(fraction: $layout.splitFraction, total: geo.size.width) }
                    pane(i, tab).frame(width: width(i, of: geo.size.width), height: geo.size.height).clipped()
                }
            }
        }
    }
    private func width(_ i: Int, of total: CGFloat) -> CGFloat? {
        guard layout.isSplit else { return nil }
        let w = total - 5   // divider (1px + 2x2 padding)
        return i == 0 ? w * layout.splitFraction : w * (1 - layout.splitFraction)
    }
    private func pane(_ i: Int, _ tab: CenterTab) -> some View {
        var session: PaneSession? { if case .session(let id) = tab { sessions.first { $0.id == id } } else { nil } }
        let number: String? = layout.isSplit ? "⌘\(i + 1)" : nil   // design: hint = pane number, not tab index
        return PaneView(tab: tab, session: session, hint: number, focused: layout.focusedPane == i, showsHeader: layout.isSplit,
                        fixtureContent: fixtureContent, actions: actions)
            .simultaneousGesture(TapGesture().onEnded { layout.focusPane(i) })
    }
}
