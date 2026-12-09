import SwiftUI
import WheelhouseCore
import WheelhouseUI

/// One 36 px result row. Selection never changes the row height; the Needs-you expansion is the one designed exception.
struct CommandBarRow: View {
    let item: CommandBarItem, selected: Bool, now: Int, theme: Theme
    var armed = true     // false: the key that approves / starts bypass is not offered yet (m5 B1)
    var scrolls = true   // false in static renders (ImageRenderer cannot draw a ScrollView)
    private var t: Theme { theme }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                leading.frame(width: 26, alignment: .center)
                Text(item.title).font(Fonts.ui).foregroundStyle(t.text.color).lineLimit(1)
                if let sub = subtitle { Text(sub).font(Fonts.ui).foregroundStyle(t.muted.color).lineLimit(1).truncationMode(.tail) }
                Spacer(minLength: 8)
                if let trailing = item.trailing { Text(trailing).font(Fonts.uiSmall).foregroundStyle(t.muted.color).lineLimit(1) }
                if let badge = item.badge { Chip(badge == "allowlisted" ? "✓ \(badge)" : badge) }
                if selected && item.enabled { ForEach(Array(shownHints.prefix(1).enumerated()), id: \.offset) { _, h in
                    HStack(spacing: 5) { KeyHint(h.keys); Text(h.label).font(Fonts.uiSmall).foregroundStyle(t.muted.color) } } }
            }
            .padding(.horizontal, 10).frame(height: CommandBarView.rowHeight)
            .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(selected ? t.selected.color : .clear))
            .padding(.horizontal, 6)
            if selected, case .needsYou(let row) = item.kind { CommandBarExpansion(row: row, theme: t, scrolls: scrolls) }
        }
        .opacity(item.enabled ? (archived ? 0.7 : 1) : 0.5)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken).accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("commandBarRow.\(item.id)")
    }

    /// ⌘↩ on a Needs-you row approves and on "New session" starts a bypass session: hidden until armed.
    private var shownHints: [KeyHintSpec] { armed ? item.hints : item.hints.filter { $0.keys != "⌘↩" || !Self.armGated(item) } }
    static func armGated(_ i: CommandBarItem) -> Bool {
        switch i.kind { case .needsYou, .action(.newSession): true; default: false }
    }
    private var needsDetail: String? { if case .needsYou(let r) = item.kind { r.reasonText } else { nil } }
    private var archived: Bool { if case .project(let p) = item.kind { p.archived } else { false } }
    private var subtitle: String? { item.enabled ? item.subtitle : item.disabledReason }
    private var spoken: String {
        ([item.title, subtitle, item.badge, selected ? needsDetail : nil] + (selected ? shownHints.map { "\($0.keys) \($0.label)" } : [])).compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder private var leading: some View {
        switch item.kind {
        case .needsYou: StateGlyph(.waiting)
        case .project(let p):
            if p.archived { Circle().strokeBorder(t.muted2.color, style: StrokeStyle(lineWidth: 1.2, dash: [2, 2])).frame(width: 9, height: 9) }
            else { StateGlyph(p.state) }
        case .session(let s): HStack(spacing: 4) { StateGlyph(s.state); AgentChip(s.agent) }
        case .action(let a): Image(systemName: Self.symbol(a)).font(Fonts.icon(13)).foregroundStyle(t.secondary.color)
        case .more: EmptyView()
        }
    }

    static func symbol(_ a: CommandBarActionID) -> String {
        switch a {
        case .addTodo: "checkmark.square"
        case .jumpToProject: "arrow.up.right"
        case .newProject: "plus"
        case .newSession: "terminal"
        case .newThrowawaySession: "terminal"   // TODO(D)
        case .archiveProject, .openArchive: "archivebox"
        case .setUpHooks: "link"
        case .manageApprovalRules: "checkmark.shield"
        }
    }
}

/// The highlighted Needs-you row: the command exactly as sanitised for display. Approvable rows show all of it (scrolls, max 120 pt)
/// because the key that approves must never act on text that is not on screen; others clamp to three lines.
struct CommandBarExpansion: View {
    let row: NeedsYouRow, theme: Theme
    var scrolls = true
    private var t: Theme { theme }

    var body: some View {
        if let raw = command {
            let d = CommandDisplay.sanitize(raw, flavour: row.isApprovable ? .approve : .review)
            VStack(alignment: .leading, spacing: 4) {
                if row.isApprovable && !scrolls {
                    Text(d.text).font(Fonts.mono(12)).foregroundStyle(t.text.color).frame(maxWidth: .infinity, alignment: .leading)
                } else if row.isApprovable {
                    ScrollView { Text(d.text).font(Fonts.mono(12)).foregroundStyle(t.text.color).textSelection(.disabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 120).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(d.text).font(Fonts.mono(12)).foregroundStyle(t.text.color).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                }
                if let cwd = row.pending?.cwd { Text("in \(CommandDisplay.sanitize(cwd, flavour: .review).oneLine)").font(Fonts.mono(12)).foregroundStyle(t.muted.color).lineLimit(1).truncationMode(.middle) }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(t.hover.color))
            .padding(.horizontal, 6).padding(.leading, 36).padding(.top, 2).padding(.bottom, 4)
            .accessibilityElement(children: .ignore).accessibilityLabel("Command").accessibilityValue(d.text)
        }
    }

    private var command: String? {
        switch row.kind { case .approvable(let p): p.command; case .permission(let i): i?.command; case .asked: nil }
    }
}
