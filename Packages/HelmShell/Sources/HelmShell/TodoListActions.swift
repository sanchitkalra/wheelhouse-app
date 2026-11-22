import Foundation
import HelmCore
import HelmUI
import os

private let log = Logger(subsystem: "app.helm", category: "todos")

extension ShellModel {
    /// Sidebar: repo-tagged, unlinked. Project view: linked to the shown project.
    public func addTodo(text: String, linkToShown: Bool) {
        let shown = shownProject
        mutateTodos { try $0.addTodo(text: text, repoId: shown?.repo.id, projectId: linkToShown ? shown?.project.id : nil, now: Int(Date().timeIntervalSince1970)) }
    }
    /// Sidebar add row: linked to `projectID` (its repo becomes the tag), or untagged for "No project".
    public func addTodo(text: String, projectID: String?) {
        let repoID = snapshot.groups.first { $0.live.contains { $0.id == projectID } }?.repo.id
        mutateTodos { try $0.addTodo(text: text, repoId: repoID, projectId: projectID, now: Int(Date().timeIntervalSince1970)) }
    }
    /// Live projects a todo can be linked to.
    public var todoProjectChoices: [TodoProjectChoice] { snapshot.groups.flatMap(\.live).map { TodoProjectChoice(id: $0.id, name: $0.project.name) } }
    public func toggleTodo(_ id: String) {
        guard let t = findTodo(id) else { return }
        mutateTodos { try $0.setTodoDone(id: id, done: t.doneAt == nil, now: Int(Date().timeIntervalSince1970)) }
    }
    public func editTodo(_ id: String, text: String) {
        guard let t = findTodo(id) else { return }
        mutateTodos { try $0.updateTodo(id: id, text: text, repoId: t.repoId, projectId: t.projectId) }
    }
    public func deleteTodo(_ id: String) { mutateTodos { try $0.deleteTodo(id: id) } }
    public func linkTodoToShown(_ id: String, _ on: Bool) {
        guard let t = findTodo(id), let p = shownProject else { return }
        mutateTodos { try $0.updateTodo(id: id, text: t.text, repoId: t.repoId ?? p.repo.id, projectId: on ? p.project.id : nil) }
    }

    func findTodo(_ id: String) -> Todo? { snapshot.todos.first { $0.id == id } ?? overview?.todos.first { $0.id == id } }
    private func mutateTodos(_ body: (HelmStore) throws -> Void) {
        guard let store else { return }
        do { try body(store); refresh() }
        catch StoreError.emptyText { /* blank is ignored */ }
        catch { log.error("todo update failed: \(String(describing: error), privacy: .public)") }
    }
}
