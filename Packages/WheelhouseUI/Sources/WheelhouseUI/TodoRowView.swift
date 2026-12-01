import SwiftUI
import WheelhouseCore

/// Todo row. Single-line todos are exactly 26px; longer text wraps and the row grows. The project chip is never clipped:
/// when it does not fit beside the text it drops to a second line. Keys: ↩ edit · ⌥↩ project menu · ⌘↩ run todo · ⌘⌫ delete.
public struct TodoRowView: View {
    @Environment(\.wheelhouseTheme) private var t
    @State private var hover = false
    @State private var draft = ""
    @State private var pickerOpen = false
    @FocusState private var focused: Bool
    let todo: Todo, repoName: String?, projectName: String?, groups: [ProjectPickerGroup], now: Int, isEditing: Bool, linkTitle: String?
    let projectArchived: Bool, showsRunPicker: Bool
    let onToggle: () -> Void, onBeginEdit: () -> Void, onCommit: (String) -> Void, onCancel: () -> Void, onDelete: () -> Void, onLink: () -> Void
    let onSetProject: (String?) -> Void, onRun: () -> Void, onNewProject: (String?) -> Void
    let onRunProject: (String) -> Void, onRunPickerDismiss: () -> Void
    public init(_ todo: Todo, repoName: String? = nil, projectName: String? = nil, groups: [ProjectPickerGroup] = [], projectArchived: Bool = false, showsRunPicker: Bool = false,
                now: Int, isEditing: Bool = false, linkTitle: String? = nil,
                onBeginEdit: @escaping () -> Void = {}, onCommit: @escaping (String) -> Void = { _ in }, onCancel: @escaping () -> Void = {},
                onDelete: @escaping () -> Void = {}, onLink: @escaping () -> Void = {}, onToggle: @escaping () -> Void = {},
                onSetProject: @escaping (String?) -> Void = { _ in }, onRun: @escaping () -> Void = {}, onNewProject: @escaping (String?) -> Void = { _ in },
                onRunProject: @escaping (String) -> Void = { _ in }, onRunPickerDismiss: @escaping () -> Void = {}) {
        self.todo = todo; self.repoName = repoName; self.projectName = projectName; self.groups = groups; self.projectArchived = projectArchived; self.showsRunPicker = showsRunPicker; self.now = now
        self.isEditing = isEditing; self.linkTitle = linkTitle
        self.onBeginEdit = onBeginEdit; self.onCommit = onCommit; self.onCancel = onCancel; self.onDelete = onDelete; self.onLink = onLink; self.onToggle = onToggle
        self.onSetProject = onSetProject; self.onRun = onRun; self.onNewProject = onNewProject
        self.onRunProject = onRunProject; self.onRunPickerDismiss = onRunPickerDismiss
    }
    /// VoiceOver label: "<text>, <project>, captured <age>".
    nonisolated public static func spokenLabel(_ todo: Todo, repoName: String?, now: Int) -> String {
        "\(todo.text)\(repoName.map { ", \($0)" } ?? ""), captured \(RelativeAge.string(since: todo.createdAt, now: now))"
    }
    private var linked: Bool { todo.projectId != nil }
    private var chipName: String? { linked ? (projectName ?? "project") : nil }

    public var body: some View {
        let done = todo.doneAt != nil
        HStack(alignment: .top, spacing: 8) {
            Button(action: onToggle) {
                Image(systemName: done ? "checkmark.square.fill" : "square").font(Fonts.icon(12)).foregroundStyle(t.muted.color).frame(width: 16, height: Metrics.row)
            }
            .buttonStyle(.plain).help(done ? "Mark not done" : "Mark done").accessibilityLabel(done ? "Mark not done" : "Mark done")
            content(done)
        }
        .padding(.horizontal, 10).frame(minHeight: Metrics.row)
        .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill((hover ? t.hover : nil)?.color ?? .clear))
        .contentShape(Rectangle()).onHover { hover = $0 }
        .popover(isPresented: Binding(get: { showsRunPicker }, set: { if !$0 { onRunPickerDismiss() } }), arrowEdge: .bottom) {
            ProjectPickerPopover(groups: groups, selected: nil, title: "Run in which project?", allowsNoProject: false,
                                 onProject: { if let id = $0 { onRunProject(id) } }, onNewProject: onNewProject, onClose: onRunPickerDismiss)
        }
        .onTapGesture(count: 2, perform: onBeginEdit)
        .focusable().focusEffectDisabled()
        .onKeyPress(keys: [.return]) { p in
            guard !isEditing else { return .ignored }   // the inline editor owns ↩ / ⌘↩ while editing
            if p.modifiers.contains(.command) { onRun() }
            else if p.modifiers.contains(.option) { if !groups.isEmpty { pickerOpen = true } }
            else { onBeginEdit() }
            return .handled
        }
        .onKeyPress(keys: [.delete]) { p in
            guard !isEditing else { return .ignored }   // ⌘⌫ in the editor deletes text, never the todo
            guard p.modifiers.contains(.command) else { return .ignored }   // ⌘⌫: a bare ⌫ never deletes (todos are never lost by accident)
            onDelete(); return .handled
        }
        .contextMenu {
            Button("Edit", action: onBeginEdit)
            Button(projectArchived ? "Resume project" : "Run todo", action: onRun)
            if !groups.isEmpty {
                Menu("Project") {
                    Button("No project") { onSetProject(nil) }
                    ForEach(groups) { g in Menu(g.name) { ForEach(g.projects) { p in Button(p.name) { onSetProject(p.id) } } } }
                }
            }
            if let linkTitle { Button(linkTitle, action: onLink) }
            Button("Delete", role: .destructive, action: onDelete)
        }
    }

    @ViewBuilder private func content(_ done: Bool) -> some View {
        if isEditing {
            TextField("Edit todo", text: $draft, axis: .vertical).textFieldStyle(.plain).font(Fonts.ui).foregroundStyle(t.text.color)
                .focused($focused).onSubmit { onCommit(draft) }.onExitCommand(perform: onCancel)
                .onAppear { draft = todo.text; focused = true }
                .padding(.vertical, 5).accessibilityLabel("Edit todo")
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { text(done).lineLimit(1).fixedSize(horizontal: true, vertical: false); Spacer(minLength: 4); meta }.frame(height: Metrics.row)
                VStack(alignment: .leading, spacing: 2) {
                    text(done).fixedSize(horizontal: false, vertical: true).padding(.top, 5)
                    HStack(spacing: 8) { meta; Spacer(minLength: 0) }.padding(.bottom, 4)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.spokenLabel(todo, repoName: chipName ?? repoName, now: now))
            .accessibilityValue(done ? "done" : "not done")
            .accessibilityAction(named: "Edit", onBeginEdit)
            .accessibilityAction(named: projectArchived ? "Resume project" : "Run todo", onRun)
            .accessibilityAction(named: "Delete", onDelete)
            .accessibilityAction(named: "Change project") { if !groups.isEmpty { pickerOpen = true } }
            .accessibilityAction(named: linkTitle ?? "Link", onLink)
        }
    }
    private func text(_ done: Bool) -> some View {
        Text(todo.text).font(Fonts.ui).foregroundStyle((done ? t.muted : t.text).color).strikethrough(done).multilineTextAlignment(.leading)
    }
    private var meta: some View {
        HStack(spacing: 8) {
            if groups.isEmpty && projectName == nil {
                if let repoName { RepoChip(repoName).fixedSize() }   // legacy callers without a project list
            } else {
                ProjectChip(label: chipName.map { "→ \($0)\(projectArchived ? " (archived)" : "")" } ?? "No project", linked: linked, groups: groups, selected: todo.projectId,
                            open: $pickerOpen, onPick: onSetProject, onNewProject: onNewProject)
            }
            Button(action: onRun) { Image(systemName: projectArchived ? "arrow.uturn.backward" : "play.fill").font(Fonts.icon(9)).foregroundStyle(t.secondary.color).frame(width: 16, height: 16) }
                .buttonStyle(.plain).opacity(hover ? 1 : 0).allowsHitTesting(hover)
                .help(projectArchived ? "Resume project  ⌘↩" : "Run in a new agent session  ⌘↩").accessibilityLabel(projectArchived ? "Resume project" : "Run todo").accessibilityHidden(!hover)
            Text(RelativeAge.string(since: todo.createdAt, now: now)).font(Fonts.uiSmall).foregroundStyle(t.muted.color).fixedSize()
        }
    }
}
