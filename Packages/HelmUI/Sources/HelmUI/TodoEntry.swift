import SwiftUI

/// A project a todo can be linked to.
public struct TodoProjectChoice: Identifiable, Equatable, Sendable {
    public var id: String, name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// Chip with a project name; click opens a popover (renders in snapshots) listing "No project" and every project.
public struct ProjectChip: View {
    @Environment(\.helmTheme) private var t
    let label: String, linked: Bool, projects: [TodoProjectChoice], selected: String?, onPick: (String?) -> Void
    @Binding var open: Bool
    public init(label: String, linked: Bool, projects: [TodoProjectChoice], selected: String?, open: Binding<Bool>, onPick: @escaping (String?) -> Void) {
        self.label = label; self.linked = linked; self.projects = projects; self.selected = selected; self._open = open; self.onPick = onPick
    }
    public var body: some View {
        Button { if !projects.isEmpty { open.toggle() } } label: {
            Text(label).font(Fonts.uiSmall).foregroundStyle((linked ? t.secondary : t.muted).color).lineLimit(1).truncationMode(.tail)
                .padding(.horizontal, 5).frame(height: 16).frame(maxWidth: 200)
                .background(RoundedRectangle(cornerRadius: Metrics.radiusChip).fill(t.hover.color))
        }
        .buttonStyle(.plain).fixedSize()
        .help("Project: \(label). Click to change  ⌥↩").accessibilityLabel("Project, \(linked ? label : "none"). Change")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    row("No project", id: nil)
                    ForEach(projects) { p in row(p.name, id: p.id) }
                }.padding(4)
            }
            .frame(width: 220).frame(maxHeight: 260)
        }
    }
    private func row(_ title: String, id: String?) -> some View {
        ActionRow(title, systemImage: id == selected ? "checkmark" : "folder") { open = false; onPick(id) }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Sidebar "Add todo" row; becomes an inline field (label "New todo") with a project chip. ↩ saves and keeps the field, esc cancels, blank is ignored.
/// The chip defaults to `defaultProjectID` (the selected project) and can be changed, including to "No project".
public struct TodoAddRow: View {
    @Environment(\.helmTheme) private var t
    @State private var text = ""
    @State private var picked: String??   // nil = untouched: follow the default
    @State private var pickerOpen = false
    @FocusState private var focused: Bool
    let isAdding: Bool, projects: [TodoProjectChoice], defaultProjectID: String?
    let onBegin: () -> Void, onSubmit: (String) -> Void, onSubmitProject: ((String, String?) -> Void)?, onCancel: () -> Void
    public init(isAdding: Bool, projects: [TodoProjectChoice] = [], defaultProjectID: String? = nil, onBegin: @escaping () -> Void,
                onSubmit: @escaping (String) -> Void, onSubmitProject: ((String, String?) -> Void)? = nil, onCancel: @escaping () -> Void) {
        self.isAdding = isAdding; self.projects = projects; self.defaultProjectID = defaultProjectID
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
                if !projects.isEmpty {
                    let name = projects.first { $0.id == project }?.name
                    ProjectChip(label: name ?? "No project", linked: name != nil, projects: projects, selected: project, open: $pickerOpen) { picked = .some($0) }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4).frame(minHeight: Metrics.row).frame(maxWidth: .infinity, alignment: .leading)
            .onAppear { focused = true }
        } else {
            ActionRow("Add todo", systemImage: "plus", action: onBegin).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
