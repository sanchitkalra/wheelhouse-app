import SwiftUI
import WheelhouseUI
import WheelhouseReader

/// Heading filter used by the outline: case-insensitive substring over titles.
enum OutlineFilter {
    static func apply(_ items: [OutlineItem], query: String) -> [OutlineItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? items : items.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }
    /// Arrow-key movement, clamped (no wrap: the list is short and the ends are meaningful).
    static func move(_ index: Int, by d: Int, count: Int) -> Int { count == 0 ? 0 : min(max(index + d, 0), count - 1) }
}

/// ⌘⇧O: type to filter, up/down, return scrolls to the heading, esc closes (focus goes back to the reader).
struct ReaderOutlinePopover: View {
    @Environment(\.wheelhouseTheme) private var t
    let items: [OutlineItem]
    var onChoose: (OutlineItem) -> Void, onClose: () -> Void
    @State private var query = ""
    @State private var index = 0
    @FocusState private var focused: Bool

    var body: some View {
        let shown = OutlineFilter.apply(items, query: query)
        VStack(spacing: 0) {
            TextField("Filter headings", text: $query).textFieldStyle(.plain).font(Fonts.ui).padding(10).focused($focused)
                .onSubmit { if shown.indices.contains(index) { onChoose(shown[index]) } }
                .onChange(of: query) { _, _ in index = 0 }
                .accessibilityLabel("Filter headings")
            Rectangle().fill(t.border.color).frame(height: Metrics.hairline)
            if shown.isEmpty {
                Text(items.isEmpty ? "No headings" : "No match").font(Fonts.uiSmall).foregroundStyle(t.muted.color).padding(14)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(shown.enumerated()), id: \.element.id) { i, it in
                                Button { onChoose(it) } label: {
                                    Text(it.title).font(it.level <= 1 ? Fonts.uiMedium : Fonts.ui).lineLimit(1)
                                        .foregroundStyle((it.level <= 2 ? t.text : t.secondary).color)
                                        .padding(.leading, CGFloat(max(0, it.level - 1)) * 12 + 10).padding(.trailing, 10)
                                        .frame(maxWidth: .infinity, minHeight: Metrics.row, alignment: .leading)
                                        .background(i == index ? t.selected.color : .clear).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).id(it.id)
                                .accessibilityLabel("\(it.title), heading level \(it.level)").accessibilityAddTraits(i == index ? .isSelected : [])
                            }
                        }
                    }
                    .onChange(of: index) { _, i in if shown.indices.contains(i) { proxy.scrollTo(shown[i].id) } }
                }
            }
        }
        .frame(width: 320, height: min(CGFloat(max(shown.count, 1)) * Metrics.row + 44, 360))
        .onAppear { focused = true }
        .onKeyPress(.downArrow) { index = OutlineFilter.move(index, by: 1, count: shown.count); return .handled }
        .onKeyPress(.upArrow) { index = OutlineFilter.move(index, by: -1, count: shown.count); return .handled }
        .onKeyPress(.escape) { onClose(); return .handled }
        .accessibilityElement(children: .contain).accessibilityLabel("Outline")
    }
}
