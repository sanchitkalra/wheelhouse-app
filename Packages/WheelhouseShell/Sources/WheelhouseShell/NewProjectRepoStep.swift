import SwiftUI
import WheelhouseCore
import WheelhouseUI

/// Step 1: search field (auto-focused; ↑↓ moves the highlight, ↩ chooses), repo cards, "Choose folder…" row.
struct RepoStep: View {
    @Environment(\.wheelhouseTheme) private var t
    @Bindable var model: NewProjectModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Repository").font(Fonts.uiSmall).foregroundStyle(t.secondary.color)
            TextField("Search repositories", text: $model.repoQuery).textFieldStyle(.plain).font(Fonts.ui).foregroundStyle(t.text.color)
                .padding(.horizontal, 8).frame(height: 30).background(FieldBackground())
                .focused($focused).accessibilityLabel("Search repositories")
                .onSubmit { Task { await model.chooseHighlighted() } }
                .onKeyPress(.upArrow) { model.moveHighlight(-1); return .handled }
                .onKeyPress(.downArrow) { model.moveHighlight(1); return .handled }
            list
            if let e = model.repoError { FieldError(e.message) }
        }
        .onAppear { focused = true }
        .task { if model.repoChoices.isEmpty { await model.loadChoices() } }
    }

    private var list: some View {
        let rows = model.filteredChoices
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 2) {
                    if model.isLoadingChoices { note("Looking for repositories…") }
                    else if model.repoChoices.isEmpty { note("No repositories yet. Choose a folder to add one.") }
                    else if rows.isEmpty { note("No matches for “\(model.repoQuery)”") }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, c in
                        RepoCardRow(choice: c, selected: model.isSelected(c), highlighted: model.highlighted == i) {
                            model.highlighted = i; Task { await model.chooseHighlighted() }
                        }.id(c.id)
                    }
                    folderRow(highlighted: model.highlighted == rows.count)
                }
                .padding(4)
            }
            .background(FieldBackground())
            .onChange(of: model.highlighted) { _, i in if rows.indices.contains(i) { proxy.scrollTo(rows[i].id) } }
        }
    }
    private func note(_ s: String) -> some View {
        Text(s).font(Fonts.uiSmall).foregroundStyle(t.muted.color).frame(maxWidth: .infinity, alignment: .leading).padding(8)
    }
    private func folderRow(highlighted: Bool) -> some View {
        Button { Task { await model.chooseFolder() } } label: {
            HStack(spacing: 8) {
                Image(systemName: "folder").font(Fonts.icon(12)).foregroundStyle(t.muted.color)
                Text("Choose folder…").font(Fonts.ui).foregroundStyle(t.secondary.color)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(height: Metrics.row + 4).contentShape(Rectangle())
            .overlay(RoundedRectangle(cornerRadius: Metrics.radiusButton).stroke(highlighted ? t.accent.color : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain).accessibilityLabel("Choose folder").help("Pick a repository folder from disk")
    }
}

/// Optional "start a session with this todo": agent + Normal/Bypass; off by default, bypass never preselected.
struct StartSessionOptions: View {
    @Environment(\.wheelhouseTheme) private var t
    @Bindable var model: NewProjectModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Start a session with this todo as the first prompt", isOn: $model.startWithTodo)
                .toggleStyle(.checkbox).font(Fonts.ui).foregroundStyle(t.text.color)
            if model.startWithTodo {
                if model.availableAgents.isEmpty {
                    Text("No agents found").font(Fonts.uiSmall).foregroundStyle(t.muted.color)
                } else {
                    HStack(spacing: 8) {
                        Picker("Agent", selection: $model.agent) {
                            ForEach(model.availableAgents) { Text($0.name).tag(Optional($0.id)) }
                        }.labelsHidden().pickerStyle(.menu).fixedSize().accessibilityLabel("Agent")
                        Picker("Mode", selection: $model.bypass) {
                            Text("Normal").tag(false)
                            if supportsBypass { Text("Bypass permissions").tag(true) }
                        }.labelsHidden().pickerStyle(.segmented).fixedSize().accessibilityLabel("Mode")
                    }
                    if model.bypass, let n = note { Text(n).font(Fonts.uiSmall).foregroundStyle(t.accent.color) }
                }
            }
        }
    }
    private var chosen: PickerAgent? { model.availableAgents.first { $0.id == model.agent } }
    private var supportsBypass: Bool { chosen?.supportsBypass == true }
    private var note: String? { chosen.map(\.bypassNote).flatMap { $0.isEmpty ? nil : $0 } }
}
