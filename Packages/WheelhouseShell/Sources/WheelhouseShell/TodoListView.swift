import SwiftUI
import WheelhouseCore
import WheelhouseUI

/// Sidebar Todos tab: inline add (with project chip), toggle, edit, delete, re-project, run todo, empty state.
struct TodoListView: View {
    @Bindable var model: ShellModel
    @State private var adding = false
    @State private var editing: String?
    var body: some View {
        let todos = model.snapshot.todos, groups = model.todoPickerGroups
        VStack(spacing: 0) {
            TodoAddRow(isAdding: adding, groups: groups, defaultProjectID: model.selectedProjectID, onBegin: { adding = true },
                       onSubmit: { model.addTodo(text: $0, linkToShown: false) },
                       onSubmitProject: { model.addTodo(text: $0, projectID: $1) },
                       onNewProject: { model.newProject(forDraft: $0, repoID: $1) }, onCancel: { adding = false })
            if todos.isEmpty { EmptyState(title: "No todos", message: "Capture a task to come back to.", systemImage: "checkmark.square").padding(.top, 16) }
            ForEach(todos) { t in
                let info = model.todoProjectInfo(t)
                TodoRowView(t, repoName: model.snapshot.todoRepoNames[t.repoId ?? ""], projectName: info?.name, groups: groups, projectArchived: info?.archived == true,
                            showsRunPicker: model.runPickerTodoID == t.id,
                            now: model.now, isEditing: editing == t.id, linkTitle: linkTitle(t),
                            onBeginEdit: { editing = t.id },
                            onCommit: { text in
                                if TodoAddRow.cleaned(text) != nil { model.editTodo(t.id, text: text) }
                                editing = nil
                            },
                            onCancel: { editing = nil },
                            onDelete: { model.deleteTodo(t.id) },
                            onLink: { model.linkTodoToShown(t.id, t.projectId == nil || t.projectId != model.shownProject?.project.id) },
                            onToggle: { model.toggleTodo(t.id) },
                            onSetProject: { model.setTodoProject(t.id, projectID: $0) },
                            onRun: { model.runTodo(t.id) },
                            onNewProject: { model.startTodoAsProject(t.id, repoID: $0) },
                            onRunProject: { model.runTodo(t.id, in: $0) },
                            onRunPickerDismiss: { model.runPickerTodoID = nil })
            }
        }
    }
    private func linkTitle(_ t: Todo) -> String? {
        guard let p = model.shownProject?.project, !p.isThrowaway else { return nil }   // todos never link to a throwaway
        return t.projectId == p.id ? "Unlink" : "Link to \(p.name)"
    }
}
