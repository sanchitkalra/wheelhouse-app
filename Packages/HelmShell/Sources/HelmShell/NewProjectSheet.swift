import SwiftUI
import HelmCore
import HelmUI

/// ⌘N: name, repo, worktree. 480 wide, fixed height so steps never shift the layout.
struct NewProjectSheet: View {
    @Environment(\.helmTheme) private var t
    @Bindable var model: NewProjectModel
    let onCancel: () -> Void, onCreated: (Project) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BeaconMark(size: 22)
                Text("New project").font(Fonts.uiMedium).foregroundStyle(t.text.color)
                Spacer()
                Text("Step \(model.step.rawValue + 1) of 3").font(Fonts.uiSmall).foregroundStyle(t.muted.color)
            }
            .padding(.bottom, 16)
            Group {
                switch model.step {
                case .name: NameStep(model: model, submit: next)
                case .repo: RepoStep(model: model)
                case .worktree: WorktreeStep(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .padding(20).frame(width: 480, height: 440).background(t.panel.color)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction).buttonStyle(SheetButtonStyle())
            Spacer()
            if model.step != .name { Button("Back") { model.back() }.buttonStyle(SheetButtonStyle()).help("Previous step") }
            Button { next() } label: {
                Text(model.step == .worktree ? "Create project ↩" : "Next ↩")
            }
            .keyboardShortcut(.defaultAction).buttonStyle(SheetButtonStyle(primary: true)).disabled(!model.canAdvance)
            .accessibilityLabel(model.step == .worktree ? "Create project" : "Next")
        }
    }
    private func next() { Task { if let p = await model.advance() { onCreated(p) } } }
}

private struct NameStep: View {
    @Environment(\.helmTheme) private var t
    @Bindable var model: NewProjectModel
    let submit: () -> Void
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Project name").font(Fonts.uiSmall).foregroundStyle(t.secondary.color)
            TextField("Project name", text: $model.name).textFieldStyle(.plain).font(Fonts.ui).foregroundStyle(t.text.color)
                .padding(.horizontal, 8).frame(height: 30).background(FieldBackground())
                .focused($focused).onSubmit(submit).accessibilityLabel("Project name")
            if let e = model.nameError { FieldError(e) }
            Text("branch \(model.derivedBranch)").font(Fonts.mono(11)).foregroundStyle(t.muted.color).lineLimit(1)
        }
        .onAppear { focused = true }
    }
}

private struct RepoStep: View {
    @Environment(\.helmTheme) private var t
    @Bindable var model: NewProjectModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Repository").font(Fonts.uiSmall).foregroundStyle(t.secondary.color)
            VStack(spacing: 0) {
                ForEach(model.repoChoices, id: \.path) { r in
                    let on = model.repo?.path == r.path
                    Button { Task { await model.choose(path: r.path) } } label: {
                        HStack(spacing: 8) {
                            Image(systemName: on ? "largecircle.fill.circle" : "circle").font(Fonts.icon(12)).foregroundStyle((on ? t.accent : t.muted).color)
                            Text(r.name).font(Fonts.ui).foregroundStyle(t.text.color)
                            Text(ProjectFormat.tilde(r.path)).font(Fonts.mono(11)).foregroundStyle(t.muted.color).lineLimit(1).truncationMode(.head)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8).frame(height: Metrics.row + 4).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("\(r.name), \(r.path)").accessibilityAddTraits(on ? .isSelected : [])
                }
                ActionRow("Choose folder…", systemImage: "folder") { Task { await model.chooseFolder() } }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(4).background(FieldBackground())
            if let e = model.repoError { FieldError(e.message) }
        }
    }
}

private struct WorktreeStep: View {
    @Environment(\.helmTheme) private var t
    @Bindable var model: NewProjectModel
    @State private var showBase = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            field("Branch", text: $model.branch, mono: true)
            ForEach(Array(model.conflicts.enumerated()), id: \.offset) { _, c in if isBranch(c) { conflict(c) } }
            field("Worktree folder", text: $model.worktreePath, mono: true) {
                Button("Choose…") { Task { await model.chooseWorktreeFolder() } }.buttonStyle(SheetButtonStyle()).help("Choose the parent folder")
            }
            ForEach(Array(model.conflicts.enumerated()), id: \.offset) { _, c in if isPath(c) { conflict(c) } }
            ForEach(Array(model.conflicts.enumerated()), id: \.offset) { _, c in if !isBranch(c) && !isPath(c) { conflict(c) } }
            if let e = model.error, !model.conflicts.contains(e) { ErrorDetails(error: e) }
            if let f = model.failure { FieldError(f) }
            DisclosureGroup("Branch from", isExpanded: $showBase) {
                Picker("Branch from", selection: $model.baseBranch) {
                    ForEach(model.branches, id: \.self) { Text($0).tag(Optional($0)) }
                }.labelsHidden().pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(Fonts.uiSmall).foregroundStyle(t.secondary.color)
        }
        .task(id: [model.branch, model.worktreePath, model.baseBranch ?? ""]) {   // 250 ms after the last edit
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { await model.refreshPreflight() }
        }
    }
    private func isBranch(_ c: GitWorktreeError) -> Bool {
        switch c { case .branchExists, .invalidBranchName, .branchCheckedOut: true; default: false }
    }
    private func isPath(_ c: GitWorktreeError) -> Bool {
        switch c { case .pathExists, .pathNotWritable: true; default: false }
    }
    private func conflict(_ c: GitWorktreeError) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            ErrorDetails(error: c)
            if let s = c.suggestion {
                Button("Use \(s)") { model.applySuggestion(for: c) }
                    .buttonStyle(SheetButtonStyle()).help("Use \(s)")
            }
        }
    }
    private func field<A: View>(_ title: String, text: Binding<String>, mono: Bool, @ViewBuilder accessory: () -> A = { EmptyView() }) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Fonts.uiSmall).foregroundStyle(t.secondary.color)
            HStack(spacing: 6) {
                TextField(title, text: text).textFieldStyle(.plain).font(mono ? Fonts.mono(12) : Fonts.ui).foregroundStyle(t.text.color)
                    .padding(.horizontal, 8).frame(height: 30).background(FieldBackground()).accessibilityLabel(title)
                accessory()
            }
        }
    }
}
