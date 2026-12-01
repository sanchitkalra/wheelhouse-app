import SwiftUI

/// Two-level project picker: repo, then project. Search field on top (auto-focused).
/// Keys: ↑↓ move · ↩ choose / enter repo · → enter repo · ← or esc back (esc at the top closes).
public struct ProjectPickerPopover: View {
    @Environment(\.wheelhouseTheme) private var t
    @State private var model: ProjectPickerModel
    @FocusState private var focused: Bool
    let title: String?, selected: String?
    let onProject: (String?) -> Void, onNewProject: (String?) -> Void, onClose: () -> Void

    public init(groups: [ProjectPickerGroup], selected: String?, title: String? = nil, allowsNoProject: Bool = true,
                onProject: @escaping (String?) -> Void, onNewProject: @escaping (String?) -> Void, onClose: @escaping () -> Void) {
        _model = State(initialValue: ProjectPickerModel(groups: groups, allowsNoProject: allowsNoProject))
        self.selected = selected; self.title = title
        self.onProject = onProject; self.onNewProject = onNewProject; self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title { Text(title).font(Fonts.uiSmall).foregroundStyle(t.muted.color).padding(.horizontal, 12).padding(.top, 8) }
            if let g = model.group {
                Button { model.back() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(Fonts.icon(10))
                        Text(g.name).font(Fonts.uiMedium).lineLimit(1)
                    }.foregroundStyle(t.secondary.color).padding(.horizontal, 12).frame(height: Metrics.row)
                }
                .buttonStyle(.plain).help("Back to repositories  ←").accessibilityLabel("Back to repositories")
            }
            TextField(model.inRepo ? "Search projects" : "Search repositories", text: $model.query).textFieldStyle(.plain)
                .font(Fonts.ui).foregroundStyle(t.text.color).padding(.horizontal, 8).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(t.hover.color))
                .padding(8).focused($focused).accessibilityLabel(model.inRepo ? "Search projects" : "Search repositories")
                .onSubmit { finish(model.activateHighlighted()) }
                .onKeyPress(.upArrow) { model.move(-1); return .handled }
                .onKeyPress(.downArrow) { model.move(1); return .handled }
                .onKeyPress(.rightArrow) { model.query.isEmpty && model.enterHighlighted() ? .handled : .ignored }
                .onKeyPress(.leftArrow) { model.query.isEmpty && model.inRepo && model.back() ? .handled : .ignored }
                .onKeyPress(.escape) { if !model.back() { onClose() }; return .handled }
            list
        }
        .frame(width: 260).padding(.bottom, 4).onAppear { focused = true }
    }

    private var list: some View {
        let rows = model.rows
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 1) {
                    if rows.count == 1, case .newProject = rows[0], !model.query.isEmpty {
                        Text("No matches for “\(model.query)”").font(Fonts.uiSmall).foregroundStyle(t.muted.color).padding(8)
                    }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in row(r, on: i == model.highlighted).id(r.id).onTapGesture { finish(model.click(i)) } }
                }.padding(.horizontal, 4)
            }
            .frame(maxHeight: 260).fixedSize(horizontal: false, vertical: rows.count < 9)
            .onChange(of: model.highlighted) { _, i in if rows.indices.contains(i) { proxy.scrollTo(rows[i].id) } }
        }
    }

    private func finish(_ p: ProjectPickerModel.Pick?) {
        switch p {
        case .project(let id)?: onProject(id)
        case .newProject(let r)?: onNewProject(r)
        case nil: break
        }
    }

    private func row(_ r: ProjectPickerModel.Row, on: Bool) -> some View {
        let (icon, text, trailing, label): (String, String, String?, String) = switch r {
        case .noProject: ("circle.slash", "No project", selected == nil ? "checkmark" : nil, "No project")
        case .repo(_, let n, let c): ("folder", n, "chevron.right", "\(n), \(c) project\(c == 1 ? "" : "s"). Open")
        case .project(let id, let n): ("arrow.triangle.branch", n, id == selected ? "checkmark" : nil, n)
        case .newProject(_, let title): ("plus", title, nil, title)
        }
        return HStack(spacing: 6) {
            Image(systemName: icon).font(Fonts.icon(11)).foregroundStyle(t.muted.color).frame(width: 14)
            Text(text).font(Fonts.ui).foregroundStyle(t.text.color).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            if case .repo(_, _, let c) = r { Text("\(c)").font(Fonts.uiSmall).foregroundStyle(t.muted.color) }
            if let trailing { Image(systemName: trailing).font(Fonts.icon(10)).foregroundStyle(t.muted.color) }
        }
        .padding(.horizontal, 8).frame(height: Metrics.row).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Metrics.radiusButton).fill(on ? t.selected.color : .clear))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}
