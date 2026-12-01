import SwiftUI
import WheelhouseCore
import WheelhouseUI

/// Right column: linked todos and pull requests.
struct ProjectSideColumn: View {
    @Environment(\.wheelhouseTheme) private var t
    let data: ProjectViewData, actions: ProjectActions
    @State private var adding = false
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel("Todos")
                if data.overview.todos.isEmpty { Text("No linked todos").font(Fonts.uiSmall).foregroundStyle(t.muted.color).padding(.vertical, 4) }
                ForEach(data.overview.todos) { todo in
                    ProjectTodoRow(todo: todo, now: data.now) { actions.onToggleTodo(todo.id) }
                }
                TodoAddRow(isAdding: adding, onBegin: { adding = true }, onSubmit: { actions.onAddTodo($0) }, onCancel: { adding = false })
                    .padding(.horizontal, -8)
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Pull requests")
                prs
            }
        }
        .padding(20)
    }
    @ViewBuilder private var prs: some View {
        switch data.pullRequests {
        case nil: EmptyView()   // loading shows nothing (no spinner)
        case .list(let l) where l.isEmpty: muted("No pull requests")
        case .list(let l): ForEach(l) { pr in prRow(pr) }
        case .unavailable(let r): muted(ProjectFormat.prUnavailable(r))
        }
    }
    private func muted(_ s: String) -> some View { Text(s).font(Fonts.uiSmall).foregroundStyle(t.muted.color) }
    private func prRow(_ pr: PullRequestInfo) -> some View {
        let sub = ProjectFormat.prSubline(pr, calendar: data.calendar)
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: "arrow.triangle.pull").font(Fonts.icon(11)).foregroundStyle(t.muted.color).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "#\(pr.number) \(pr.title)").font(Fonts.ui).foregroundStyle(t.text.color).lineLimit(2)
                Text(sub).font(Fonts.uiSmall).foregroundStyle(t.muted.color).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine).accessibilityLabel("Pull request \(pr.number), \(pr.title), \(sub)")
    }
}

struct ProjectTodoRow: View {
    @Environment(\.wheelhouseTheme) private var t
    let todo: Todo, now: Int, onToggle: () -> Void
    private static func age(_ s: Int, _ n: Int) -> String { RelativeAge.string(since: s, now: n) }
    var body: some View {
        let done = todo.doneAt != nil
        HStack(alignment: .top, spacing: 8) {
            Button(action: onToggle) {
                Image(systemName: done ? "checkmark.square.fill" : "square").font(Fonts.icon(12)).foregroundStyle(t.muted.color).padding(.top, 1)
            }
            .buttonStyle(.plain).help(done ? "Mark not done" : "Mark done").accessibilityLabel(done ? "Mark not done" : "Mark done")
            VStack(alignment: .leading, spacing: 2) {
                Text(todo.text).font(Fonts.ui).foregroundStyle((done ? t.muted : t.text).color).strikethrough(done)
                Text(ProjectFormat.todoSource(todo, now: now, age: Self.age)).font(Fonts.uiSmall).foregroundStyle(t.muted.color)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(todo.text), \(ProjectFormat.todoSource(todo, now: now, age: Self.age))")
            .accessibilityValue(done ? "done" : "not done")
        }
    }
}
