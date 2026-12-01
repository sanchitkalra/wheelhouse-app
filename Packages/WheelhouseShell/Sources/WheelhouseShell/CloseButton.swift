import SwiftUI
import WheelhouseUI

/// Small "×" that closes a tab. Sits beside (not inside) the tab's own button.
struct CloseButton: View {
    @Environment(\.wheelhouseTheme) private var t
    let label: String, action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(Fonts.icon(9)).foregroundStyle((hover ? t.text : t.muted).color).frame(width: 18, height: 18)
                .background(RoundedRectangle(cornerRadius: Metrics.radiusChip).fill(hover ? t.hover.color : .clear)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help("\(label)  ⌘W").accessibilityLabel(label)
    }
}
