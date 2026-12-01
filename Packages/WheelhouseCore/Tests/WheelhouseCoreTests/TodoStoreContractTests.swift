import Foundation
import Testing
@testable import WheelhouseCore

// docs/contracts/m4.md section 3 (todos). Ambiguity: the contract gives no todo-by-id getter; reads go through
// todos(projectId:) (linked) or the sidebar snapshot (all open + recent done).
@Suite struct TodoStoreContractTests {
    private func store() throws -> WheelhouseStore {
        let s = try baseStore(); try addRepoRow(s, "r2"); try addProjectRow(s, "p2"); return s
    }

    @Test func addTodoTrimsAndCapsLength() throws {
        let s = try store()
        let t = try s.addTodo(text: "  write the thing \n", repoId: "r1", projectId: "p1", source: "from review", id: "t1", now: T0)
        #expect(t == Todo(id: "t1", repoId: "r1", projectId: "p1", text: "write the thing", source: "from review", createdAt: T0, doneAt: nil))
        let long = try s.addTodo(text: String(repeating: "x", count: 250), repoId: nil, projectId: "p1", source: nil, id: "t2", now: T0)
        #expect(long.text.count == 200)
        #expect(try s.todos(projectId: "p1").first { $0.id == "t2" }?.text.count == 200)
        let exact = try s.addTodo(text: String(repeating: "y", count: 200), repoId: nil, projectId: nil, source: nil, id: "t3", now: T0)
        #expect(exact.text.count == 200)
    }

    @Test func addTodoBlankThrows() throws {
        let s = try store()
        for blank in ["", "  ", "\n"] {
            #expect(anyError { _ = try s.addTodo(text: blank, repoId: "r1", projectId: nil, source: nil, id: "tb", now: T0) } as? StoreError == .emptyText)
        }
        #expect(try s.sidebarSnapshot(now: T0).todos.isEmpty)
    }

    @Test func setTodoDoneRoundTrips() throws {
        let s = try store()
        _ = try s.addTodo(text: "a", repoId: nil, projectId: "p1", source: nil, id: "t1", now: T0)
        try s.setTodoDone(id: "t1", done: true, now: T0 + 60)
        #expect(try s.todos(projectId: "p1").first?.doneAt == T0 + 60)
        try s.setTodoDone(id: "t1", done: false, now: T0 + 120)
        #expect(try s.todos(projectId: "p1").first?.doneAt == nil)
    }

    @Test func updateTodoTextAndRetag() throws {
        let s = try store()
        _ = try s.addTodo(text: "a", repoId: "r1", projectId: nil, source: nil, id: "t1", now: T0)
        try s.updateTodo(id: "t1", text: "  b edited ", repoId: "r2", projectId: "p2")
        let t = try #require(try s.todos(projectId: "p2").first)
        #expect(t.id == "t1" && t.text == "b edited" && t.repoId == "r2" && t.projectId == "p2" && t.createdAt == T0)
        try s.updateTodo(id: "t1", text: "b edited", repoId: "r2", projectId: nil)        // unlink
        #expect(try s.todos(projectId: "p2").isEmpty)
        #expect(try s.sidebarSnapshot(now: T0).todos.map(\.id) == ["t1"])
    }

    @Test func updateTodoBlankTextThrowsAndKeepsRow() throws {
        let s = try store()
        _ = try s.addTodo(text: "keep", repoId: nil, projectId: "p1", source: nil, id: "t1", now: T0)
        #expect(anyError { try s.updateTodo(id: "t1", text: "   ", repoId: nil, projectId: "p1") } as? StoreError == .emptyText)
        #expect(try s.todos(projectId: "p1").first?.text == "keep")
    }

    @Test func deleteTodoRemovesRow() throws {
        let s = try store()
        _ = try s.addTodo(text: "a", repoId: "r1", projectId: "p1", source: nil, id: "t1", now: T0)
        _ = try s.addTodo(text: "b", repoId: "r1", projectId: "p1", source: nil, id: "t2", now: T0 + 1)
        try s.deleteTodo(id: "t1")
        #expect(try s.todos(projectId: "p1").map(\.id) == ["t2"])
        #expect(try s.sidebarSnapshot(now: T0 + 2).todos.map(\.id) == ["t2"])
    }

    @Test func todosForProjectOnlyLinked() throws {
        let s = try store()
        _ = try s.addTodo(text: "linked", repoId: "r1", projectId: "p1", source: nil, id: "a", now: T0)
        _ = try s.addTodo(text: "repo only", repoId: "r1", projectId: nil, source: nil, id: "b", now: T0)
        _ = try s.addTodo(text: "other project", repoId: "r1", projectId: "p2", source: nil, id: "c", now: T0)
        #expect(try s.todos(projectId: "p1").map(\.id) == ["a"])
        #expect(try s.todos(projectId: "p2").map(\.id) == ["c"])
        #expect(try s.todos(projectId: "nope").isEmpty)
    }

    @Test func insertTodoStillWorks() throws {
        let s = try store()
        try s.insert(Todo(id: "raw", repoId: "r1", projectId: "p1", text: "raw", createdAt: T0))
        #expect(try s.todos(projectId: "p1").map(\.id) == ["raw"])
    }
}
