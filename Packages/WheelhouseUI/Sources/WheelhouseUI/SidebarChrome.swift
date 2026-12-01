import SwiftUI
import WheelhouseCore

public struct SegmentedTabs: View {
    public struct Item: Identifiable, Equatable, Sendable {
        public var id: String, title: String, count: Int?, systemImage: String?
        public init(id: String, title: String, count: Int? = nil, systemImage: String? = nil) { self.id = id; self.title = title; self.count = count; self.systemImage = systemImage }
    }
    @Environment(\.wheelhouseTheme) private var t
    let items: [Item]
    @Binding var selection: String
    public init(_ items: [Item], selection: Binding<String>) { self.items = items; self._selection = selection }
    public var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { it in
                let on = it.id == selection
                Button { selection = it.id } label: {
                    HStack(spacing: 4) {
                        if let img = it.systemImage { Image(systemName: img).font(Fonts.icon(10)) }
                        Text(it.title).font(Fonts.uiSmall.weight(on ? .medium : .regular))
                        if let c = it.count { Text("\(c)").font(Fonts.uiSmall).foregroundStyle(t.muted.color) }
                    }
                    .foregroundStyle((on ? t.text : t.muted).color)
                    .padding(.horizontal, 5).frame(height: 24).fixedSize()
                }
                .buttonStyle(RowButtonStyle(selected: on))
                .accessibilityLabel("\(it.title)" + (it.count.map { ", \($0)" } ?? ""))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Metrics.radiusButton + 2).fill(t.bg.color))
        .overlay(RoundedRectangle(cornerRadius: Metrics.radiusButton + 2).stroke(t.border.color, lineWidth: Metrics.hairline))
    }
}

/// Accent-tinted strip: up to 3 rows then "+N more", count + ⌘U.
public struct NeedsYouStrip: View {
    @Environment(\.wheelhouseTheme) private var t
    let items: [SidebarSnapshot.NeedsYouItem], now: Int, onSelect: (SidebarSnapshot.NeedsYouItem) -> Void
    public static let maxRows = 3
    public init(_ items: [SidebarSnapshot.NeedsYouItem], now: Int, onSelect: @escaping (SidebarSnapshot.NeedsYouItem) -> Void = { _ in }) {
        self.items = items; self.now = now; self.onSelect = onSelect
    }
    public var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    StateGlyph(.waiting, size: 10)
                    Text("Needs you").font(Fonts.uiMedium).foregroundStyle(t.text.color)
                    Text("\(items.count)").font(Fonts.uiSmall.weight(.medium)).foregroundStyle(t.accentFg.color)
                        .padding(.horizontal, 5).frame(height: 16)
                        .background(RoundedRectangle(cornerRadius: Metrics.radiusChip).fill(t.accentLine.color))
                    Spacer()
                    KeyHint("⌘U")
                }
                .padding(.horizontal, 8).frame(height: 28)
                ForEach(items.prefix(Self.maxRows)) { it in
                    Button { onSelect(it) } label: {
                        HStack(alignment: .top, spacing: 6) {
                            StateGlyph(.waiting, size: 10).padding(.top, 2)
                            VStack(alignment: .leading, spacing: 0) {
                                HStack {
                                    Text(it.projectName).font(Fonts.ui).foregroundStyle(t.text.color).lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(RelativeAge.string(since: it.since, now: now)).font(Fonts.uiSmall).foregroundStyle(t.muted.color)
                                }
                                Text(it.reason).font(Fonts.uiSmall).foregroundStyle(t.secondary.color).lineLimit(1).truncationMode(.tail)
                            }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 2).frame(height: 38)
                    }
                    .buttonStyle(RowButtonStyle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(it.projectName), waiting on you. \(it.reason)")
                    .accessibilityIdentifier("needsYou.\(it.id)")
                }
                if items.count > Self.maxRows {
                    Text("+\(items.count - Self.maxRows) more · \(items[Self.maxRows].projectName)")
                        .font(Fonts.uiSmall).foregroundStyle(t.accentFg.color).lineLimit(1)
                        .padding(.horizontal, 8).padding(.leading, 16).frame(height: 22, alignment: .leading)
                }
            }
            .padding(.bottom, 4)
            .background(RoundedRectangle(cornerRadius: Metrics.radiusPanel).fill(t.accentBg.color))
            .overlay(RoundedRectangle(cornerRadius: Metrics.radiusPanel).stroke(t.accentLine.color, lineWidth: Metrics.hairline))
        }
    }
}
