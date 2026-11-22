import SwiftUI
import HelmUI

/// Small "×" that closes a tab. Sits beside (not inside) the tab's own button.
struct CloseButton: View {
    @Environment(\.helmTheme) private var t
    let label: String, action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(Fonts.icon(9)).foregroundStyle(t.muted.color).frame(width: 18, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("\(label)  ⌘W").accessibilityLabel(label)
    }
}
