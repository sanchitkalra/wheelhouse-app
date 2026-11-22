import SwiftUI
import HelmCore
import HelmUI

/// Sessions grouped by day; clusters of parallel sessions sit side by side (equal width, wrapping after 3).
struct ProjectTimeline: View {
    @Environment(\.helmTheme) private var t
    let data: ProjectViewData, actions: ProjectActions, blocked: Bool
    @State private var pendingRemove: Session?
    static let perRow = 3
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if data.overview.days.isEmpty {
                EmptyState(title: "No sessions yet", message: "Start one with New session ⌘T.", systemImage: "square.stack.3d.up").padding(.top, 24)
            }
            ForEach(data.overview.days) { day in
                let l = ProjectFormat.dayLabel(dayStart: day.dayStart, now: data.now, calendar: data.calendar)
                VStack(alignment: .leading, spacing: 8) {
                    HStack { SectionLabel(l.title); Spacer(); Text(l.date).font(Fonts.uiSmall).foregroundStyle(t.muted.color) }
                        .padding(.leading, 56).accessibilityElement(children: .combine)
                    ForEach(Array(day.clusters.enumerated()), id: \.offset) { _, c in cluster(c) }
                }
            }
        }
        .padding(.horizontal, 32).padding(.vertical, 20)
        .alert(pendingRemove.map { "Remove “\($0.title)”?" } ?? "Remove session?", isPresented: Binding(get: { pendingRemove != nil }, set: { if !$0 { pendingRemove = nil } }),
               presenting: pendingRemove) { s in
            Button("Remove", role: .destructive) { actions.onRemoveSession(s.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("This deletes its history, including any sub-sessions, and closes its terminal if it is running.") }
    }

    private func cluster(_ sessions: [Session]) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(ProjectFormat.time(sessions[0].startedAt, calendar: data.calendar)).font(Fonts.mono(11)).foregroundStyle(t.muted.color)
                if sessions.count > 1 { Text("parallel").font(Fonts.mono(10)).foregroundStyle(t.muted2.color) }
            }
            .frame(width: 48, alignment: .trailing).padding(.top, 10)
            VStack(spacing: 8) {
                ForEach(Array(Self.chunks(sessions).enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(row) { s in card(s) }
                        ForEach(0..<(sessions.count > Self.perRow ? Self.perRow - row.count : 0), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
                    }
                }
            }
        }
    }
    static func chunks(_ s: [Session]) -> [[Session]] { stride(from: 0, to: s.count, by: perRow).map { Array(s[$0..<min($0 + perRow, s.count)]) } }

    @ViewBuilder private func card(_ s: Session) -> some View {
        TimelineCard(session: s, glyph: ProjectFormat.glyph(for: s, run: data.runStates[s.id]), now: data.now,
                     openable: !data.isArchived && !blocked, onOpen: { actions.onOpenSession(s.id) }, onRemove: { pendingRemove = s })
    }
}

/// Card + hover ✕ (replaces the duration, so nothing shifts) + right-click "Remove session…"; removal always asks first.
struct TimelineCard: View {
    @Environment(\.helmTheme) private var t
    @State private var hover = false
    let session: Session, glyph: SessionState, now: Int, openable: Bool, onOpen: () -> Void, onRemove: () -> Void
    var body: some View {
        let c = SessionCard(session: session, glyph: glyph, now: now, hideDuration: hover)
        ZStack(alignment: .topTrailing) {
            if openable { Button(action: onOpen) { c }.buttonStyle(.plain).accessibilityAddTraits(.isButton) } else { c }   // archived: not clickable
            if hover {
                Button(action: onRemove) {
                    Image(systemName: "xmark").font(Fonts.icon(10, weight: .semibold)).foregroundStyle(t.secondary.color).frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.top, 8).padding(.trailing, 8)
                .help("Remove session…").accessibilityLabel("Remove session \(session.title)")
            }
        }
        .onHover { hover = $0 }
        .contextMenu { Button("Remove session…", role: .destructive, action: onRemove) }
        .accessibilityAction(named: "Remove session", onRemove)
    }
}

struct SessionCard: View {
    @Environment(\.helmTheme) private var t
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
