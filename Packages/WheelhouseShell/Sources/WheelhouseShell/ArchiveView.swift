import SwiftUI
import WheelhouseCore
import WheelhouseUI

/// Pure grouping/search helpers for the Archive view (unit-testable, no views).
enum ArchiveGrouping {
    struct Group: Identifiable, Equatable { var id: String; var name: String; var rows: [ArchivedRow] }
    /// Grouped by repo (A to Z, the scoped repo first); rows keep the store's order inside a group.
    static func groups(_ rows: [ArchivedRow], scopeRepoID: String?) -> [Group] {
        let by = Dictionary(grouping: rows, by: \.repoId)
        return by.map { Group(id: $0.key, name: $0.value[0].repoName, rows: $0.value) }
            .sorted { ($0.id == scopeRepoID ? 0 : 1, $0.name.lowercased()) < ($1.id == scopeRepoID ? 0 : 1, $1.name.lowercased()) }
    }
    static func emptyCopy(query: String) -> String {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty ? "No archived projects" : "No matches for “\(q)”"
    }
    /// Highlight after `delta` steps in the flat order, clamped.
    static func moved(_ id: String?, by delta: Int, in flat: [ArchivedRow]) -> String? {
        guard !flat.isEmpty else { return nil }
        let i = flat.firstIndex { $0.id == id } ?? (delta > 0 ? -1 : flat.count)
        return flat[min(max(i + delta, 0), flat.count - 1)].id
    }
}

/// Old popover filter (name substring), kept for the existing contract test.
enum ArchivePopover {
    static func filtered(_ p: [Project], _ f: String) -> [Project] {
        let q = f.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? p : p.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }
}

/// Main-area Archive view: search (auto-focused), ↑↓ highlight, ↩ resumes the highlighted project, esc returns.
struct ArchiveView: View {
    @Environment(\.wheelhouseTheme) private var t
    @Bindable var model: ShellModel
    @State private var query = ""
    @State private var rows: [ArchivedRow] = []
    @State private var highlight: String?
    @State private var expanded: Set<String> = []   // repo ids showing every row
    @FocusState private var focused: Bool
    static let cap = 25   // rows rendered per repo group until "Show more"

    private var groups: [ArchiveGrouping.Group] { ArchiveGrouping.groups(rows, scopeRepoID: model.archiveScopeRepoID) }
    private var flat: [ArchivedRow] { groups.flatMap(\.rows) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Archive").font(Fonts.title).foregroundStyle(t.text.color).accessibilityAddTraits(.isHeader)
                Spacer()
                KeyHint("esc")
                ShellIconButton("xmark", label: "Close archive", help: "Close archive  esc") { model.closeArchiveView() }
            }
            .padding(.horizontal, 32).padding(.top, 24).padding(.bottom, 12)
            TextField("Search archived projects", text: $query).textFieldStyle(.plain).font(Fonts.ui).foregroundStyle(t.text.color)
                .padding(.horizontal, 8).frame(height: 30).background(FieldBackground()).focused($focused)
                .onKeyPress(keys: [.upArrow]) { _ in move(-1) }
                .onKeyPress(keys: [.downArrow]) { _ in move(1) }
                .onSubmit(resumeHighlighted)
                .accessibilityLabel("Search archived projects")
                .padding(.horizontal, 32).padding(.bottom, 12)
            Rectangle().fill(t.border.color).frame(height: Metrics.hairline)
            if rows.isEmpty {
                Text(ArchiveGrouping.emptyCopy(query: query)).font(Fonts.ui).foregroundStyle(t.muted.color)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityLabel(ArchiveGrouping.emptyCopy(query: query))
            } else { list }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(t.terminal.color)
        .onKeyPress(keys: [.upArrow]) { _ in move(-1) }
        .onKeyPress(keys: [.downArrow]) { _ in move(1) }
        .onExitCommand { model.closeArchiveView() }
        .onAppear { focused = true; load(initial: true) }
        .onChange(of: query) { _, _ in load(initial: false) }
        .accessibilityElement(children: .contain).accessibilityLabel("Archive")
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(groups) { g in
                        VStack(alignment: .leading, spacing: 2) {
                            SectionLabel(g.name).padding(.horizontal, 8).padding(.bottom, 2)
                            ForEach(expanded.contains(g.id) ? g.rows : Array(g.rows.prefix(Self.cap))) { r in ArchiveRowView(row: r, highlighted: r.id == highlight, calendar: .current,
                                                                  onSelect: { highlight = r.id }, onResume: { resume(r.id) }).id(r.id) }
                            if !expanded.contains(g.id), g.rows.count > Self.cap {
                                Button("Show more (\(g.rows.count - Self.cap))") { expanded.insert(g.id) }
                                    .buttonStyle(.plain).font(Fonts.uiSmall).foregroundStyle(t.accentFg.color).padding(.horizontal, 8).frame(height: 28)
                                    .accessibilityLabel("Show \(g.rows.count - Self.cap) more archived projects in \(g.name)")
                            }
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.vertical, 16)
            }
            .onChange(of: highlight) { _, h in if let h { proxy.scrollTo(h) } }
        }
    }

    private func load(initial: Bool) {
        rows = model.archivedRows(search: query)
        if !initial { expanded = []; highlight = nil }   // never leave ↩ on a row hidden past the per-repo cap
        if initial, let r = model.archiveScopeRepoID, let first = groups.first(where: { $0.id == r })?.rows.first { highlight = first.id }
        else if !flat.contains(where: { $0.id == highlight }) { highlight = flat.first?.id }
    }
    private func move(_ d: Int) -> KeyPress.Result {
        highlight = ArchiveGrouping.moved(highlight, by: d, in: flat)
        if let h = highlight, let g = groups.first(where: { $0.rows.contains { $0.id == h } }) { expanded.insert(g.id) }   // reveal hidden rows as ↑↓ reaches them
        return .handled
    }
    private func resumeHighlighted() { if let h = highlight { resume(h) } }
    private func resume(_ id: String) { Task { await model.resumeArchived(id: id) } }
}

private struct ArchiveRowView: View {
    @Environment(\.wheelhouseTheme) private var t
    let row: ArchivedRow, highlighted: Bool, calendar: Calendar, onSelect: () -> Void, onResume: () -> Void
    var body: some View {
        let date = ProjectFormat.date(row.lastActiveAt, "MMM d, yyyy", calendar: calendar)
        let sessions = "\(row.sessionCount) session\(row.sessionCount == 1 ? "" : "s")"
        HStack(spacing: 12) {
            Text(row.name).font(Fonts.ui).foregroundStyle(t.text.color).lineLimit(1)
            if let b = row.branch { Text(b).font(Fonts.mono(11)).foregroundStyle(t.muted.color).lineLimit(1).truncationMode(.middle) }
            Spacer(minLength: 8)
            Text(sessions).font(Fonts.uiSmall).foregroundStyle(t.muted.color).fixedSize()
            Text(date).font(Fonts.uiSmall).foregroundStyle(t.muted.color).fixedSize()
            Button(action: onResume) {
                HStack(spacing: 6) { Text("Resume project"); KeyHint("↩").opacity(highlighted ? 1 : 0) }
                    .font(Fonts.ui).foregroundStyle(t.text.color).padding(.horizontal, 10).frame(height: 24)
                    .overlay(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(t.borderStrong.color, lineWidth: Metrics.hairline))
            }
            .buttonStyle(.plain).help("Resume \(row.name)  ↩").accessibilityLabel("Resume project \(row.name)")
        }
        .padding(.horizontal, 8).frame(height: 36)
        .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(highlighted ? t.selected.color : .clear))
        .contentShape(Rectangle()).onTapGesture(perform: onSelect)
        .accessibilityElement(children: .contain).accessibilityAddTraits(highlighted ? .isSelected : [])
        .accessibilityLabel("\(row.name), \(row.repoName), last active \(date), \(sessions)")
    }
}
