import SwiftUI
import WheelhouseUI

/// Location, branch and (when dirty) a glyph-plus-text warning. Informational only: it never disables Start.
struct ThrowawayChipRow: View {
    @Environment(\.wheelhouseTheme) private var t
    let note: ThrowawayNote
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: ThrowawayGlyph.row.symbol).font(Fonts.icon(10)).foregroundStyle(t.muted.color)
            Text(note.location).font(Fonts.uiSmall).foregroundStyle(t.secondary.color).lineLimit(1).truncationMode(.middle)
            if !note.branch.isEmpty { Text(note.branch).font(Fonts.uiSmall).foregroundStyle(t.secondary.color).lineLimit(1) }
            if let w = note.warningText {
                HStack(spacing: 4) {
                    Image(systemName: ThrowawayGlyph.warning.symbol).font(Fonts.icon(10))
                    Text(w)
                }
                .font(Fonts.uiSmall).foregroundStyle(t.error.color).help(ThrowawayGlyph.warning.help)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(note.accessibilityLabel)
    }
}
