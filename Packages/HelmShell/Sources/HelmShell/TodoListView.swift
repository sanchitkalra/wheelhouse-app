import SwiftUI
import HelmCore
import HelmUI

/// Sidebar Todos tab: inline add, toggle, edit, delete, link/unlink, empty state. Rows are always 26 px.
struct TodoListView: View {
    @Bindable var model: ShellModel
    @State private var adding = false
    @State private var editing: String?
    var body: some View {
        let todos = model.snapshot.todos
        VStack(spacing: 0) {
            TodoAddRow(isAdding: adding, onBegin: { adding = true },
                       onSubmit: { model.addTodo(text: $0, linkToShown: false) }, onCancel: { adding = false })
            if todos.isEmpty { EmptyState(title: "No todos", message: "Capture a task to come back to.", systemImage: "checkmark.square").padding(.top, 16) }
            ForEach(todos) { t in
                TodoRowView(t, repoName: model.snapshot.todoRepoNames[t.repoId ?? ""], now: model.now, isEditing: editing == t.id, linkTitle: linkTitle(t),
                            onBeginEdit: { editing = t.id },
                            onCommit: { text in
                                if TodoAddRow.cleaned(text) != nil { model.editTodo(t.id, text: text) }
                                editing = nil
                            },
                            onCancel: { editing = nil },
                            onDelete: { model.deleteTodo(t.id) },
                            onLink: { model.linkTodoToShown(t.id, t.projectId == nil || t.projectId != model.shownProject?.project.id) },
                            onToggle: { model.toggleTodo(t.id) })
            }
        }
    }
    private func linkTitle(_ t: Todo) -> String? {
        guard let p = model.shownProject?.project else { return nil }
        return t.projectId == p.id ? "Unlink" : "Link to \(p.name)"
    }
}
