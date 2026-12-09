import Foundation
import GRDB

extension WheelhouseStore {
    @discardableResult
    public func addTodo(text: String, repoId: String? = nil, projectId: String? = nil, source: String? = nil,
                        id: String = UUID().uuidString, now: Int) throws -> Todo {
        let t = Self.cleanTodoText(text)
        guard !t.isEmpty else { throw StoreError.emptyText }
        let todo = Todo(id: id, repoId: repoId, projectId: Self.noThrowaway(projectId), text: t, source: source, createdAt: now)
        try insert(todo)
        return todo
    }

    public func setTodoDone(id: String, done: Bool, now: Int) throws {
        try update("UPDATE todos SET done_at = ? WHERE id = ?", [done ? now : nil, id], missing: id)
    }

    public func updateTodo(id: String, text: String, repoId: String?, projectId: String?) throws {
        let t = Self.cleanTodoText(text)
        guard !t.isEmpty else { throw StoreError.emptyText }
        try update("UPDATE todos SET text = ?, repo_id = ?, project_id = ? WHERE id = ?", [t, repoId, Self.noThrowaway(projectId), id], missing: id)
    }

    public func deleteTodo(id: String) throws {
        try db.write { try $0.execute(sql: "DELETE FROM todos WHERE id = ?", arguments: [id]) }
    }

    /// Open (created desc) then done (done desc, max 20).
    public func todos(projectId: String) throws -> [Todo] {
        try db.read { try Self.todos($0, projectId: projectId) }
    }

    static func todos(_ db: Database, projectId: String) throws -> [Todo] {
        let open = try Todo.filter(Column("project_id") == projectId && Column("done_at") == nil)
            .order(Column("created_at").desc, Column("id")).fetchAll(db)
        let done = try Todo.filter(Column("project_id") == projectId && Column("done_at") != nil)
            .order(Column("done_at").desc, Column("id")).limit(20).fetchAll(db)
        return open + done
    }

    /// T8: a todo never links to a throwaway (stored as NULL).
    static func noThrowaway(_ projectId: String?) -> String? {
        projectId.flatMap { Throwaway.isThrowaway(projectID: $0) ? nil : $0 }
    }

    private static func cleanTodoText(_ s: String) -> String {
        String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
