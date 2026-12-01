import SwiftUI

public enum RelativeAge {
    /// "now", "5m", "3h", "2d" (compact, as in the canvas).
    public static func string(since: Int, now: Int) -> String {
        let d = max(0, now - since)
        switch d { case ..<60: return "now"; case ..<3600: return "\(d / 60)m"; case ..<86400: return "\(d / 3600)h"; default: return "\(d / 86400)d" }
    }
}

/// Row button style: hover + pressed + selected backgrounds. Never changes layout.
struct RowButtonStyle: ButtonStyle {
    var selected = false
    func makeBody(configuration: Configuration) -> some View { RowBody(configuration: configuration, selected: selected) }
    struct RowBody: View {
        let configuration: Configuration, selected: Bool
        @Environment(\.wheelhouseTheme) private var t
        @State private var hover = false
        var body: some View {
            let fill = configuration.isPressed ? t.selected : (selected ? t.selected : (hover ? t.hover : nil))
            configuration.label.contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(fill?.color ?? .clear))
                .onHover { hover = $0 }
                .animation(.easeOut(duration: Metrics.motion), value: hover)
        }
    }
}
