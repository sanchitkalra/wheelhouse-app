import SwiftUI
import WheelhouseCore
import WheelhouseUI

/// ⌘N: repo, name, worktree. 480 wide, fixed height so steps never shift the layout.
struct NewProjectSheet: View {
    @Environment(\.wheelhouseTheme) private var t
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
                if model.resolvingContext { Text("Looking at the repository…").font(Fonts.uiSmall).foregroundStyle(t.muted.color) }
                else { switch model.step {
                case .repo: RepoStep(model: model)
                case .name: NameStep(model: model, submit: next)
                case .worktree: WorktreeStep(model: model)
                } }
            }
            .task { await model.begin() }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .padding(20).frame(width: 480, height: 440).background(t.panel.color).accessibilityIdentifier("newProjectSheet")
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction).buttonStyle(SheetButtonStyle())
            Spacer()
            if model.step != .repo { Button("Back") { model.back() }.buttonStyle(SheetButtonStyle()).help("Previous step") }
            Button { next() } label: {
                Text(model.step == .worktree ? "Create project ↩" : "Next ↩")
            }
            .keyboardShortcut(model.step == .worktree ? .defaultAction : nil).buttonStyle(SheetButtonStyle(primary: true))   // the repo/name steps submit from their own field.disabled(!model.canAdvance)
            .accessibilityLabel(model.step == .worktree ? "Create project" : "Next")
        }
    }
    private func next() { Task { if let p = await model.advance() { onCreated(p) } } }
}

private struct NameStep: View {
    @Environment(\.wheelhouseTheme) private var t
    @Bindable var model: NewProjectModel
    let submit: () -> Void
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.showsRepoLine, let r = model.repo {
                HStack(spacing: 4) {
                    Text("Repository: \(r.name) ·").font(Fonts.uiSmall).foregroundStyle(t.secondary.color).lineLimit(1)
                    Button("Change") { model.back() }.buttonStyle(.plain).font(Fonts.uiSmall).foregroundStyle(t.accent.color)
                        .help("Choose a different repository").accessibilityLabel("Change repository")
                }.padding(.bottom, 4)
            }
            Text("Project name").font(Fonts.uiSmall).foregroundStyle(t.secondary.color)
            TextField("Project name", text: $model.name).textFieldStyle(.plain).font(Fonts.ui).foregroundStyle(t.text.color)
                .padding(.horizontal, 8).frame(height: 30).background(FieldBackground())
                .focused($focused).onSubmit(submit).accessibilityLabel("Project name")
            if let e = model.nameError { FieldError(e) }
            Text("branch \(model.derivedBranch)").font(Fonts.mono(11)).foregroundStyle(t.muted.color).lineLimit(1)
            if model.firstPrompt != nil { StartSessionOptions(model: model).padding(.top, 8) }
        }
        .onAppear { focused = true }
    }
}

private struct WorktreeStep: View {
    @Environment(\.wheelhouseTheme) private var t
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
