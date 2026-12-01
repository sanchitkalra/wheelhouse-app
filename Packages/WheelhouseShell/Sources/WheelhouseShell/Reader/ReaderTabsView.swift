import SwiftUI
import WheelhouseUI

/// File tabs: kind icon, name, `● editing` (static dot + word in the working token), close on hover/active. Scrolls horizontally.
struct ReaderTabsView: View {
    let items: [ReaderTabItem]
    var onSelect: (String) -> Void = { _ in }
    var onClose: (String) -> Void = { _ in }
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) { ForEach(items) { ReaderTabButton(item: $0, onSelect: onSelect, onClose: onClose) } }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Reader tabs")
    }
}

private struct ReaderTabButton: View {
    @Environment(\.wheelhouseTheme) private var t
    @State private var hover = false
    let item: ReaderTabItem
    let onSelect: (String) -> Void, onClose: (String) -> Void
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: item.icon).font(Fonts.icon(11)).foregroundStyle((item.active ? t.text : t.muted).color)
            Text(item.title).lineLimit(1).strikethrough(item.deleted)
            if item.editing { Text("● editing").font(Fonts.uiSmall).foregroundStyle(t.working.color) }
            if item.deleted { Text("deleted").font(Fonts.uiSmall).foregroundStyle(t.muted.color) }
            Button { onClose(item.id) } label: {
                Image(systemName: "xmark").font(Fonts.icon(8)).foregroundStyle(t.muted.color).frame(width: 14, height: 14).contentShape(Rectangle())
            }
            .buttonStyle(.plain).opacity(item.active || hover ? 1 : 0).accessibilityLabel("Close \(item.title)").help("Close tab  ⌘W")
        }
        .font(Fonts.ui).foregroundStyle((item.active ? t.text : t.secondary).color)
        .padding(.horizontal, 12).frame(height: Metrics.tabs).fixedSize()
        .background(hover && !item.active ? t.hover.color : .clear)
        .overlay(alignment: .bottom) { if item.active { Rectangle().fill(t.text.color).frame(height: Metrics.hairline * 2) } }
        .contentShape(Rectangle()).onTapGesture { onSelect(item.id) }.onHover { hover = $0 }
        .accessibilityElement(children: .ignore).accessibilityLabel(item.label)
        .accessibilityAddTraits(item.active ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onSelect(item.id) }
        .accessibilityAction(named: "Close") { onClose(item.id) }
    }
}
