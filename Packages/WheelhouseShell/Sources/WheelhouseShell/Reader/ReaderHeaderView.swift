import SwiftUI
import WheelhouseUI
import WheelhouseReader

/// Row 1 (34 px, `Metrics.tabs`): file tabs, the needs-you badge while full, and the expand / collapse icon.
struct ReaderHeaderView: View {
    @Environment(\.wheelhouseTheme) private var t
    let model: ShellModel
    let reader: ReaderModel?
    let fixture: Bool

    private var items: [ReaderTabItem] {
        if fixture {   // canvas sample (snapshots / previews only)
            return [ReaderTabItem(id: "f1", title: "PLAN.md", icon: "doc.text", editing: false, deleted: false, active: true),
                    ReaderTabItem(id: "f2", title: "BioKycCallbackHandler.java", icon: "chevron.left.forwardslash.chevron.right", editing: true, deleted: false, active: false)]
        }
        return reader.map { ReaderTabItem.items($0.tabs, activeID: $0.activeID) } ?? []
    }

    var body: some View {
        let glyph = ReaderGlyph.shown(isFull: model.readerSize == .full)
        let waiting = model.needsYouRows.count
        HStack(spacing: 0) {
            ReaderTabsView(items: items, onSelect: { reader?.activate($0) }, onClose: { reader?.close($0) })
            if NeedsYouBadgeSpec.isVisible(count: waiting, size: model.readerSize) {
                NeedsYouBadge(count: waiting) { model.jumpToNextNeedsYou() }.padding(.trailing, 6)
            }
            ShellIconButton(glyph.symbol, label: glyph.label, help: glyph.help, active: false) { model.toggleReaderFull() }.padding(.horizontal, 8)
        }
        .frame(height: Metrics.tabs)
        .overlay(alignment: .bottom) { Rectangle().fill(t.border.color).frame(height: Metrics.hairline) }
        .onChange(of: waiting) { old, new in
            if NeedsYouBadgeSpec.shouldAnnounce(old: old, new: new, size: model.readerSize) {
                AccessibilityNotification.Announcement(NeedsYouBadgeSpec.announcement(new)).post()
            }
        }
    }
}

/// Row 2 (11 px, muted): `path · updated 4s ago`, plus the mode control. Only with a real active tab.
struct ReaderPathRow: View {
    @Environment(\.wheelhouseTheme) private var t
    let model: ShellModel
    let reader: ReaderModel
    let tab: ReaderTab

    var body: some View {
        HStack(spacing: 8) {
            TimelineView(.periodic(from: .now, by: 5)) { ctx in
                let wt = model.selectedCwd
                Text(ReaderPathLine.text(for: tab, worktree: wt, home: reader.home, now: ctx.date))
                    .font(Fonts.uiSmall).foregroundStyle(t.muted.color).lineLimit(1).truncationMode(.middle)
                    .help(tab.path).accessibilityLabel(ReaderPathLine.text(for: tab, worktree: wt, home: reader.home, now: ctx.date))
            }
            Spacer(minLength: 0)
            ReaderModeControl(tab: tab) { reader.setMode($0, for: tab.id) }
            if tab.kind == .markdown, tab.mode == .content {
                Button { model.readerOutlineOpen.toggle() } label: { Image(systemName: "list.bullet.indent").font(Fonts.icon(11)) }
                    .buttonStyle(.plain).foregroundStyle(t.secondary.color).help("Outline  ⇧⌘O").accessibilityLabel("Outline")
                    .popover(isPresented: Bindable(model).readerOutlineOpen, arrowEdge: .bottom) {
                        ReaderOutlinePopover(items: reader.outline, onChoose: { reader.scroll(toHeading: $0.id); model.readerOutlineOpen = false },
                                             onClose: { model.readerOutlineOpen = false; model.focusReaderWebView() })
                    }
            }
        }
        .padding(.horizontal, 12).frame(height: 26)
        .overlay(alignment: .bottom) { Rectangle().fill(t.border.color).frame(height: Metrics.hairline) }
    }
}

/// `Preview | Source` (markdown, HTML) or `File | Diff` (code); Diff is disabled with a tooltip when there is nothing to compare.
struct ReaderModeControl: View {
    @Environment(\.wheelhouseTheme) private var t
    let tab: ReaderTab
    let onSelect: (ReaderViewMode) -> Void
    var body: some View {
        let modes = ReaderModeLabels.modes(for: tab.kind)
        if modes.count > 1 {
            HStack(spacing: 0) {
                ForEach(modes, id: \.self) { m in
                    let enabled = m != .diff || { if case .changes = tab.hasDiff { true } else { false } }()
                    let on = m == tab.mode
                    Button { onSelect(m) } label: {
                        Text(ReaderModeLabels.title(m, kind: tab.kind)).font(Fonts.uiSmall.weight(on ? .medium : .regular))
                            .foregroundStyle((on ? t.text : t.muted).color).padding(.horizontal, 8).frame(height: 20)
                            .background(RoundedRectangle(cornerRadius: Metrics.radiusChip).fill(on ? t.selected.color : .clear))
                    }
                    .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.5)
                    .help(m == .diff ? ReaderModeLabels.diffHelp(tab.hasDiff) : ReaderModeLabels.title(m, kind: tab.kind))
                    .accessibilityLabel(ReaderModeLabels.title(m, kind: tab.kind)).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .accessibilityElement(children: .contain)
        }
    }
}
