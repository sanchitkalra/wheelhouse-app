import SwiftUI
import WheelhouseCore
import WheelhouseUI

/// The palette (frame 3): 640 px wide, 10 px radius, tokens only. The window shadow comes from the panel, not from here.
/// Keys arrive through `CommandBarModel.handle` (the panel controller translates key events); this view renders and takes clicks.
public struct CommandBarView: View {
    public static let width: CGFloat = 640, maxHeight: CGFloat = 560, rowHeight: CGFloat = 36
    @Environment(\.wheelhouseTheme) private var t
    @Bindable var model: CommandBarModel
    @Environment(\.wheelhouseFreezeMotion) private var staticRender   // WheelhouseSnapshot.render sets it: ImageRenderer cannot draw TextField or ScrollView
    @FocusState private var focused: Bool
    @State private var measured: CGFloat?   // real content height once laid out; the estimate covers the first frame (and static renders)
    @State private var announce: Task<Void, Never>?
    let onHeight: (CGFloat) -> Void

    public init(model: CommandBarModel, onHeight: @escaping (CGFloat) -> Void = { _ in }) { self.model = model; self.onHeight = onHeight }

    public var body: some View {
        VStack(spacing: 0) {
            inputRow
            Rectangle().fill(t.border.color).frame(height: Metrics.hairline)
            if !model.isTodoMode { list }
            Rectangle().fill(t.border.color).frame(height: Metrics.hairline)
            footer
        }
        .frame(width: Self.width)
        .background(t.panel.color)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusPanel))
        .overlay(RoundedRectangle(cornerRadius: Metrics.radiusPanel).stroke(t.borderStrong.color, lineWidth: Metrics.hairline))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
        .onChange(of: model.focusTick) { focused = true }
        .onAppear { focused = true }
        .onChange(of: model.query) { announceCount() }
        .accessibilityElement(children: .contain).accessibilityLabel("Command bar").accessibilityIdentifier("commandBar")
    }

    // MARK: input
    private var inputRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(Fonts.icon(14)).foregroundStyle(t.muted.color).accessibilityHidden(true)
            if model.isTodoMode { Chip("Todo") }
            if staticRender {
                HStack(spacing: 1) {
                    Rectangle().fill(t.text.color).frame(width: 1, height: 18)
                    Text(model.query.isEmpty ? model.placeholder : model.query).font(Fonts.icon(15)).foregroundStyle((model.query.isEmpty ? t.muted : t.text).color)
                    Spacer(minLength: 0)
                }
            } else {
                TextField("", text: $model.query, prompt: Text(model.placeholder).foregroundStyle(t.muted.color))
                    .textFieldStyle(.plain).font(Fonts.icon(15)).foregroundStyle(t.text.color).focused($focused)
                    .accessibilityLabel("Command bar search").accessibilityIdentifier("commandBarField")
            }
            if let chip = model.todoChip {
                Chip(chip).accessibilityLabel("Project \(chip). Tab to change")
            }
        }
        .padding(.horizontal, 16).frame(height: 48)
    }

    // MARK: list
    @ViewBuilder private var list: some View {
        if staticRender { listContent.padding(.vertical, 6) } else { scrollingList }
    }

    private var listContent: some View {
        VStack(spacing: 0) {
            if model.results.isEmpty { empty }
            ForEach(model.results.sections, id: \.0) { section, items in
                sectionHeader(section, count: items.count)
                ForEach(items) { item in
                    CommandBarRow(item: item, selected: item.id == model.highlightedID, now: model.context.now, theme: t, armed: model.isArmed, scrolls: !staticRender)
                        .onTapGesture { model.click(id: item.id) }
                }
            }
        }
    }

    private var scrollingList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                listContent
                .padding(.vertical, 6)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured = $0 }
            }
            .frame(height: min(measured ?? estimatedListHeight, Self.maxHeight - 48 - 34 - 2))
            .onChange(of: model.highlightedID) { _, id in if let id { proxy.scrollTo(id) } }
        }
    }

    private var estimatedListHeight: CGFloat {
        let r = model.results
        return CGFloat(r.sections.count) * 30 + CGFloat(r.items.count) * Self.rowHeight + 12 + (model.highlighted.map { if case .needsYou = $0.kind { 64 } else { 0 } } ?? 0)
    }

    private var empty: some View {
        Text(model.scope == .jump ? "No matches for “\(model.query)”" : "Nothing here yet")
            .font(Fonts.ui).foregroundStyle(t.muted.color).padding(16).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sectionHeader(_ s: CommandBarSection, count: Int) -> some View {
        let title: String = switch s { case .needsYou: "NEEDS YOU"; case .actions: "ACTIONS"; case .recent: "RECENT"; case .jump: "JUMP" }
        return HStack {
            Text(title).font(Fonts.uiSmall).fontWeight(.medium).tracking(0.6).foregroundStyle(t.muted.color)
            Spacer()
            if s == .needsYou, model.context.needsYou.count > 0 { Text("\(model.context.needsYou.count)").font(Fonts.uiSmall).foregroundStyle(t.muted.color) }
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
    }

    // MARK: footer
    private var footer: some View {
        HStack(spacing: 14) {
            if model.isTodoMode {
                hint("↩", "add"); hint("⌘↩", "add another"); hint("⇥", "project")
                Spacer(); KeyHint("esc"); Text("back").font(Fonts.uiSmall).foregroundStyle(t.muted.color)
            } else {
                hint("↑↓", "navigate"); hint("↩", "open"); hint("⌘\\", "open in split")
                Spacer(); KeyHint("esc")
            }
        }
        .padding(.horizontal, 16).frame(height: 34)
    }

    private func hint(_ k: String, _ label: String) -> some View {
        HStack(spacing: 5) { KeyHint(k); Text(label).font(Fonts.uiSmall).foregroundStyle(t.muted.color) }
    }

    private func announceCount() {
        announce?.cancel()
        announce = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let n = model.items.count
            AccessibilityNotification.Announcement("\(n) result\(n == 1 ? "" : "s")").post()
        }
    }
}
