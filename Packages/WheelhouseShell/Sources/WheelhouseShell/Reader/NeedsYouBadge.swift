import SwiftUI
import WheelhouseUI
import WheelhouseReader

/// `◆ 2 need you  ⌘U` in the reader header while full (m6 7.4); the one place besides the sidebar that carries the accent.
enum NeedsYouBadgeSpec {
    static func text(_ n: Int) -> String { n == 1 ? "1 needs you" : "\(n) need you" }
    static func label(_ n: Int) -> String { "Sessions waiting for you: \(n). Press command U to jump." }
    static func announcement(_ n: Int) -> String { n == 1 ? "1 session needs you" : "\(n) sessions need you" }
    /// Shown only in full (the sidebar shows it otherwise) and only when something is waiting.
    static func isVisible(count: Int, size: ReaderSize) -> Bool { count > 0 && size == .full }
    /// Announce when the count goes up while full.
    static func shouldAnnounce(old: Int, new: Int, size: ReaderSize) -> Bool { size == .full && new > old }
}

struct NeedsYouBadge: View {
    @Environment(\.wheelhouseTheme) private var t
    let count: Int
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                StateGlyph(.waiting, size: 10)
                Text(NeedsYouBadgeSpec.text(count)).font(Fonts.uiSmall.weight(.medium)).foregroundStyle(t.accentFg.color)
                KeyHint("⌘U")
            }
            .padding(.horizontal, 8).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(t.accentLine.color))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore).accessibilityLabel(NeedsYouBadgeSpec.label(count))
        .help("Jump to the next session that needs you  ⌘U")
    }
}
