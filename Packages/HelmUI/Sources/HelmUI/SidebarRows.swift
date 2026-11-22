import SwiftUI
import HelmCore

/// 26px fixed-height project row: name, ONE glyph, count only if 2+ need you, relative time.
public struct ProjectRowView: View {
    @Environment(\.helmTheme) private var t
    let row: SidebarSnapshot.ProjectRow, isSelected: Bool, now: Int, action: () -> Void
    public init(_ row: SidebarSnapshot.ProjectRow, isSelected: Bool = false, now: Int, action: @escaping () -> Void = {}) {
        self.row = row; self.isSelected = isSelected; self.now = now; self.action = action
    }
    nonisolated public static func showsCount(_ needsCount: Int) -> Bool { needsCount >= 2 }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(row.project.name).font(Fonts.ui).foregroundStyle(t.text.color).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                StateGlyph(row.state)
                if Self.showsCount(row.needsCount) {
                    Text("\(row.needsCount)").font(Fonts.uiSmall).foregroundStyle(t.accentFg.color)
                }
                Text(RelativeAge.string(since: row.project.lastActiveAt, now: now))
                    .font(Fonts.uiSmall).foregroundStyle(t.muted.color).frame(minWidth: 26, alignment: .trailing)
            }
            .padding(.leading, 26).padding(.trailing, 8).frame(height: Metrics.row)
        }
        .buttonStyle(RowButtonStyle(selected: isSelected))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.project.name), \(row.state.spokenLabel)" + (Self.showsCount(row.needsCount) ? ", \(row.needsCount) waiting" : "") + ", \(RelativeAge.string(since: row.project.lastActiveAt, now: now))")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

public struct RepoHeaderView: View {
    @Environment(\.helmTheme) private var t
    let name: String, liveCount: Int
    @Binding var isExpanded: Bool
    public init(name: String, liveCount: Int, isExpanded: Binding<Bool>) { self.name = name; self.liveCount = liveCount; self._isExpanded = isExpanded }
    public var body: some View {
        Button { isExpanded.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(Fonts.icon(8, weight: .semibold)).foregroundStyle(t.muted.color)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0)).frame(width: 10)
                Text(name).font(Fonts.uiMedium).foregroundStyle(t.secondary.color).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(liveCount) live").font(Fonts.uiSmall).foregroundStyle(t.muted.color)
            }
            .padding(.horizontal, 6).frame(height: Metrics.row)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityLabel("\(name), \(liveCount) live")
        .accessibilityValue(isExpanded ? "expanded" : "collapsed")
    }
}

public struct ArchiveRow: View {
    @Environment(\.helmTheme) private var t
    let count: Int, action: () -> Void
    public init(count: Int, action: @escaping () -> Void = {}) { self.count = count; self.action = action }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(Fonts.icon(10)).foregroundStyle(t.muted.color)
                Text("Archive · \(count)").font(Fonts.ui).foregroundStyle(t.muted.color)
                Spacer()
            }
            .padding(.leading, 26).frame(height: Metrics.row)
        }
        .buttonStyle(RowButtonStyle())
        .help("Browse archived projects").accessibilityLabel("Archive, \(count) projects")
    }
}

public struct TodoRowView: View {
    @Environment(\.helmTheme) private var t
    @State private var hover = false
    @State private var draft = ""
    @FocusState private var focused: Bool
    let todo: Todo, repoName: String?, now: Int, isEditing: Bool, linkTitle: String?
    let onToggle: () -> Void, onBeginEdit: () -> Void, onCommit: (String) -> Void, onCancel: () -> Void, onDelete: () -> Void, onLink: () -> Void
    public init(_ todo: Todo, repoName: String? = nil, now: Int, isEditing: Bool = false, linkTitle: String? = nil,
                onBeginEdit: @escaping () -> Void = {}, onCommit: @escaping (String) -> Void = { _ in }, onCancel: @escaping () -> Void = {},
                onDelete: @escaping () -> Void = {}, onLink: @escaping () -> Void = {}, onToggle: @escaping () -> Void = {}) {
        self.todo = todo; self.repoName = repoName; self.now = now; self.isEditing = isEditing; self.linkTitle = linkTitle
        self.onBeginEdit = onBeginEdit; self.onCommit = onCommit; self.onCancel = onCancel; self.onDelete = onDelete; self.onLink = onLink; self.onToggle = onToggle
    }
    /// VoiceOver label: "<text>, <repo>, captured <age>".
    nonisolated public static func spokenLabel(_ todo: Todo, repoName: String?, now: Int) -> String {
        "\(todo.text)\(repoName.map { ", \($0)" } ?? ""), captured \(RelativeAge.string(since: todo.createdAt, now: now))"
    }
    public var body: some View {
        let done = todo.doneAt != nil
        HStack(spacing: 8) {
            Button(action: onToggle) {
                Image(systemName: done ? "checkmark.square.fill" : "square").font(Fonts.icon(12)).foregroundStyle(t.muted.color).frame(width: 16, height: Metrics.row)
            }
            .buttonStyle(.plain).help(done ? "Mark not done" : "Mark done").accessibilityLabel(done ? "Mark not done" : "Mark done")
            content(done)
        }
        .padding(.horizontal, 10).frame(height: Metrics.row)
        .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill((hover ? t.hover : nil)?.color ?? .clear))
        .contentShape(Rectangle()).onHover { hover = $0 }
        .onTapGesture(count: 2, perform: onBeginEdit)
        .focusable().focusEffectDisabled()
        .onKeyPress(.return) { onBeginEdit(); return .handled }
        .onKeyPress(keys: [.delete]) { p in
            guard p.modifiers.contains(.command) else { return .ignored }   // ⌘⌫: a bare ⌫ never deletes (todos are never lost by accident)
            onDelete(); return .handled
        }
        .contextMenu {
            Button("Edit", action: onBeginEdit)
            if let linkTitle { Button(linkTitle, action: onLink) }
            Button("Delete", role: .destructive, action: onDelete)
        }
    }
    @ViewBuilder private func content(_ done: Bool) -> some View {
        if isEditing {
            TextField("Edit todo", text: $draft).textFieldStyle(.plain).font(Fonts.ui).foregroundStyle(t.text.color)
                .focused($focused).onSubmit { onCommit(draft) }.onExitCommand(perform: onCancel)
                .onAppear { draft = todo.text; focused = true }
                .accessibilityLabel("Edit todo")
        } else {
            HStack(spacing: 8) {
                Text(todo.text).font(Fonts.ui).foregroundStyle((done ? t.muted : t.text).color).strikethrough(done).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 4)
                if let repoName { RepoChip(repoName).lineLimit(1).frame(maxWidth: 64).layoutPriority(2) }   // trailing meta never truncates; the title does
                Text(RelativeAge.string(since: todo.createdAt, now: now)).font(Fonts.uiSmall).foregroundStyle(t.muted.color).fixedSize().layoutPriority(2)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.spokenLabel(todo, repoName: repoName, now: now))
            .accessibilityValue(done ? "done" : "not done")
            .accessibilityAction(named: "Edit", onBeginEdit)
            .accessibilityAction(named: "Delete", onDelete)
            .accessibilityAction(named: linkTitle ?? "Link", onLink)
        }
    }
}

/// "Add todo", "New project ⌘N", "Manager" style footer/list action.
public struct ActionRow: View {
    @Environment(\.helmTheme) private var t
    let title: String, systemImage: String, hint: String?, action: () -> Void
    public init(_ title: String, systemImage: String, hint: String? = nil, action: @escaping () -> Void = {}) {
        self.title = title; self.systemImage = systemImage; self.hint = hint; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage).font(Fonts.icon(11)).foregroundStyle(t.muted.color)
                Text(title).font(Fonts.ui).foregroundStyle(t.secondary.color)
                if let hint { KeyHint(hint) }
            }
            .padding(.horizontal, 8).frame(height: Metrics.row)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityLabel(title)
    }
}

public struct EmptyState: View {
    @Environment(\.helmTheme) private var t
    let title: String, message: String, systemImage: String
    public init(title: String, message: String, systemImage: String = "tray") { self.title = title; self.message = message; self.systemImage = systemImage }
    public var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage).font(Fonts.icon(18)).foregroundStyle(t.muted.color)
            Text(title).font(Fonts.uiMedium).foregroundStyle(t.secondary.color)
            Text(message).font(Fonts.uiSmall).foregroundStyle(t.muted.color).multilineTextAlignment(.center)
        }
        .padding(16).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
