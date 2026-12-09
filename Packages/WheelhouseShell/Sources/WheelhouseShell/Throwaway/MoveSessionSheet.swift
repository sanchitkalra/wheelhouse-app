import SwiftUI
import WheelhouseCore
import WheelhouseUI

/// Re-parent a throwaway session to a live project of the same repo. Keys: ↑↓ choose · ↩ move · esc cancel.
struct MoveSessionSheet: View {
    @Environment(\.wheelhouseTheme) private var t
    @State var model: MoveSessionModel
    let onMove: (String) -> Void, onCancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Move session to project").font(Fonts.uiMedium).foregroundStyle(t.text.color).accessibilityAddTraits(.isHeader)
                Text(model.request.title).font(Fonts.uiSmall).foregroundStyle(t.muted.color).lineLimit(1)
            }.padding(.horizontal, 16).padding(.vertical, 12)
            Rectangle().fill(t.border.color).frame(height: Metrics.hairline)
            if model.targets.isEmpty {
                Text(model.emptyText).font(Fonts.ui).foregroundStyle(t.muted.color).padding(16).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 2) { ForEach(Array(model.targets.enumerated()), id: \.element.id) { i, tg in row(i, tg) } }.padding(8)
            }
            Text(model.caveat).font(Fonts.uiSmall).foregroundStyle(t.secondary.color).padding(.horizontal, 16).padding(.bottom, 10)
                .fixedSize(horizontal: false, vertical: true)
            Rectangle().fill(t.border.color).frame(height: Metrics.hairline)
            HStack(spacing: 12) {
                hint("↑↓", "choose"); hint("↩", "move"); hint("esc", "cancel")
                Spacer()
            }.padding(.horizontal, 16).frame(height: 30)
        }
        .frame(width: 460).background(t.panel.color).accessibilityIdentifier("moveSessionSheet")
        .focusable().focused($focused).focusEffectDisabled().onAppear { focused = true }
        .onKeyPress(.upArrow) { model.step(-1); return .handled }
        .onKeyPress(.downArrow) { model.step(1); return .handled }
        .onKeyPress(keys: [.return]) { _ in if let c = model.chosen { onMove(c.id) }; return .handled }
        .onKeyPress(.escape) { onCancel(); return .handled }
    }

    private func row(_ i: Int, _ tg: MoveSessionModel.Target) -> some View {
        let on = i == model.selection
        return Button { model.selection = i; onMove(tg.id) } label: {
            HStack(spacing: 8) {
                Text(tg.name).font(Fonts.ui).foregroundStyle(t.text.color).lineLimit(1)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 8).frame(height: 32).contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(on ? t.selected.color : .clear))
        }
        .buttonStyle(.plain).accessibilityLabel("Move to \(tg.name)").accessibilityAddTraits(on ? .isSelected : [])
    }
    private func hint(_ k: String, _ label: String) -> some View {
        HStack(spacing: 5) { KeyHint(k); Text(label).font(Fonts.uiSmall).foregroundStyle(t.muted.color) }
    }
}
