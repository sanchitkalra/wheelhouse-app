import SwiftUI

/// A project a todo can be linked to.
public struct TodoProjectChoice: Identifiable, Equatable, Sendable {
    public var id: String, name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// Chip with a project name; click opens the two-level `ProjectPickerPopover` (renders in snapshots).
public struct ProjectChip: View {
    @Environment(\.wheelhouseTheme) private var t
    let label: String, linked: Bool, groups: [ProjectPickerGroup], selected: String?, onPick: (String?) -> Void, onNewProject: (String?) -> Void
    @Binding var open: Bool
    public init(label: String, linked: Bool, groups: [ProjectPickerGroup], selected: String?, open: Binding<Bool>,
                onPick: @escaping (String?) -> Void, onNewProject: @escaping (String?) -> Void = { _ in }) {
        self.label = label; self.linked = linked; self.groups = groups; self.selected = selected; self._open = open
        self.onPick = onPick; self.onNewProject = onNewProject
    }
    public var body: some View {
        Button { open.toggle() } label: {
            Text(label).font(Fonts.uiSmall).foregroundStyle((linked ? t.secondary : t.muted).color).lineLimit(1).truncationMode(.tail)
                .padding(.horizontal, 5).frame(height: 16).frame(maxWidth: 200)
                .background(RoundedRectangle(cornerRadius: Metrics.radiusChip).fill(t.hover.color))
        }
        .buttonStyle(.plain).fixedSize()
        .help("Project: \(label). Click to change  ⌥↩").accessibilityLabel("Project, \(linked ? label : "none"). Change")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            ProjectPickerPopover(groups: groups, selected: selected,
                                 onProject: { open = false; onPick($0) }, onNewProject: { open = false; onNewProject($0) }, onClose: { open = false })
        }
    }
}

/// Sidebar "Add todo" row; becomes an inline field (label "New todo") with a project chip. ↩ saves and keeps the field, esc cancels, blank is ignored.
/// The chip defaults to `defaultProjectID` (the selected project) and can be changed, including to "No project".
public struct TodoAddRow: View {
    @Environment(\.wheelhouseTheme) private var t
    @State private var text = ""
    @State private var picked: String??   // nil = untouched: follow the default
    @State private var pickerOpen = false
    @FocusState private var focused: Bool
    let isAdding: Bool, groups: [ProjectPickerGroup], defaultProjectID: String?
    let onBegin: () -> Void, onSubmit: (String) -> Void, onSubmitProject: ((String, String?) -> Void)?, onCancel: () -> Void
    let onNewProject: ((String, String?) -> Void)?   // (draft text, repo id): the todo is saved first, then the sheet opens
    public init(isAdding: Bool, groups: [ProjectPickerGroup] = [], defaultProjectID: String? = nil, onBegin: @escaping () -> Void,
                onSubmit: @escaping (String) -> Void, onSubmitProject: ((String, String?) -> Void)? = nil, onNewProject: ((String, String?) -> Void)? = nil,
                onCancel: @escaping () -> Void) {
        self.isAdding = isAdding; self.groups = groups; self.onNewProject = onNewProject; self.defaultProjectID = defaultProjectID
        self.onBegin = onBegin; self.onSubmit = onSubmit; self.onSubmitProject = onSubmitProject; self.onCancel = onCancel
    }
    /// Trimmed text to save, nil when blank.
    nonisolated public static func cleaned(_ s: String) -> String? {
        let c = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return c.isEmpty ? nil : c
    }
    private var project: String? { picked ?? defaultProjectID }
    private func save() {
        if let c = Self.cleaned(text) { if let onSubmitProject { onSubmitProject(c, project) } else { onSubmit(c) }; text = "" }
        focused = true
    }
    public var body: some View {
        if isAdding {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(Fonts.icon(11)).foregroundStyle(t.muted.color)
                TextField("New todo", text: $text, axis: .vertical).textFieldStyle(.plain).font(Fonts.ui).foregroundStyle(t.text.color)
                    .lineLimit(1...4).focused($focused).accessibilityLabel("New todo")
                    .onSubmit(save).onExitCommand { text = ""; onCancel() }
                if !groups.isEmpty {
                    let name = groups.flatMap(\.projects).first { $0.id == project }?.name
                    ProjectChip(label: name ?? "No project", linked: name != nil, groups: groups, selected: project, open: $pickerOpen,
                                onPick: { picked = .some($0) }, onNewProject: { repo in onNewProject?(Self.cleaned(text) ?? "", repo); text = "" })
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4).frame(minHeight: Metrics.row).frame(maxWidth: .infinity, alignment: .leading)
            .onAppear { focused = true }
        } else {
            ActionRow("Add todo", systemImage: "plus", action: onBegin).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
