import SwiftUI
import WheelhouseCore
import WheelhouseUI

/// Sessions grouped by day, most recent first, one card per row.
struct ProjectTimeline: View {
    @Environment(\.wheelhouseTheme) private var t
    let data: ProjectViewData, actions: ProjectActions, blocked: Bool
    @State private var pendingRemove: Session?
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if data.overview.days.isEmpty {
                if data.overview.project.isThrowaway {
                    EmptyState(title: "No throwaway sessions", message: "Start one with New Throwaway Session ⇧⌘N. It runs in your main checkout, on its current branch.", systemImage: ThrowawayGlyph.row.symbol).padding(.top, 24)
                } else {
                    EmptyState(title: "No sessions yet", message: "Start one with New session ⌘T.", systemImage: "square.stack.3d.up").padding(.top, 24)
                }
            }
            ForEach(data.overview.days) { day in
                let l = ProjectFormat.dayLabel(dayStart: day.dayStart, now: data.now, calendar: data.calendar)
                VStack(alignment: .leading, spacing: 8) {
                    HStack { SectionLabel(l.title); Spacer(); Text(l.date).font(Fonts.uiSmall).foregroundStyle(t.muted.color) }
                        .padding(.leading, 56).accessibilityElement(children: .combine)
                    ForEach(day.sessions) { row($0) }
                }
            }
        }
        .padding(.horizontal, 32).padding(.vertical, 20)
        .sheet(item: $pendingRemove) { s in
            ConfirmSheet(title: "Remove “\(s.title)”?", message: "This deletes its history, including any sub-sessions, and closes its terminal if it is running.",
                         confirmTitle: "Remove", destructive: true, onCancel: { pendingRemove = nil },
                         onConfirm: { pendingRemove = nil; actions.onRemoveSession(s.id) })
        }
    }

    private func row(_ s: Session) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(ProjectFormat.time(s.startedAt, calendar: data.calendar)).font(Fonts.mono(11)).foregroundStyle(t.muted.color)
                .frame(width: 48, alignment: .trailing).padding(.top, 10)
            card(s)
        }
    }

    @ViewBuilder private func card(_ s: Session) -> some View {
        TimelineCard(session: s, glyph: ProjectFormat.glyph(for: s, run: data.runStates[s.id]), now: data.now,
                     openable: !data.isArchived && !blocked, onOpen: { actions.onOpenSession(s.id) }, onRemove: { pendingRemove = s },
                     onMove: data.overview.project.isThrowaway && !data.isArchived ? { actions.onMoveSession(s.id) } : nil)
    }
}

/// Card + hover ✕ (replaces the duration, so nothing shifts) + right-click "Remove session…"; removal always asks first.
struct TimelineCard: View {
    @Environment(\.wheelhouseTheme) private var t
    @State private var hover = false
    let session: Session, glyph: SessionState, now: Int, openable: Bool, onOpen: () -> Void, onRemove: () -> Void
    var onMove: (() -> Void)? = nil   // throwaway cards only
    var body: some View {
        let c = SessionCard(session: session, glyph: glyph, now: now, hideDuration: hover)
        ZStack(alignment: .topTrailing) {
            if openable { Button(action: onOpen) { c }.buttonStyle(.plain).accessibilityAddTraits(.isButton) } else { c }   // archived: not clickable
            if hover {
                HStack(spacing: 0) {
                    if let onMove {
                        Button(action: onMove) {
                            Image(systemName: ThrowawayGlyph.move.symbol).font(Fonts.icon(10, weight: .semibold)).foregroundStyle(t.secondary.color).frame(width: 22, height: 22).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help(ThrowawayGlyph.move.help).accessibilityLabel("\(ThrowawayGlyph.move.label) \(session.title)")
                    }
                    Button(action: onRemove) {
                        Image(systemName: "xmark").font(Fonts.icon(10, weight: .semibold)).foregroundStyle(t.secondary.color).frame(width: 22, height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Remove session…").accessibilityLabel("Remove session \(session.title)")
                }.padding(.top, 8).padding(.trailing, 8)
            }
        }
        .onHover { hover = $0 }
        .contextMenu {
            if let onMove { Button("\(ThrowawayGlyph.move.help)", action: onMove) }
            Button("Remove session…", role: .destructive, action: onRemove)
        }
        .accessibilityAction(named: "Remove session", onRemove)
        .accessibilityActions { if let onMove { Button(ThrowawayGlyph.move.label, action: onMove) } }
    }
}

struct SessionCard: View {
    @Environment(\.wheelhouseTheme) private var t
    let session: Session, glyph: SessionState, now: Int
    var hideDuration = false
    var body: some View {
        let dur = ProjectFormat.duration(start: session.startedAt, end: session.endedAt, now: now)
        let summary = ProjectFormat.summary(for: session)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                AgentChip(session.agent)
                Text(session.title).font(Fonts.uiMedium).foregroundStyle(t.text.color).lineLimit(1)
                StateGlyph(glyph)
                Spacer(minLength: 4)
                Text(dur).font(Fonts.mono(11)).foregroundStyle(t.muted.color).opacity(hideDuration ? 0 : 1)
            }
            Text(summary).font(Fonts.ui).foregroundStyle(t.secondary.color).lineLimit(2).multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Metrics.radiusPanel).fill(t.panel.color))
        .overlay(RoundedRectangle(cornerRadius: Metrics.radiusPanel).stroke(t.border.color, lineWidth: Metrics.hairline))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(session.agent.displayName) \(session.title), \(glyph.spokenLabel), \(dur), \(summary)")
    }
}
