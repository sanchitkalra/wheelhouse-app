import Foundation
import HelmCore
import HelmAgents

/// What the New project sheet starts with when it is opened from a todo.
public struct NewProjectPrefill: Equatable {
    public var name: String
    public var repoPath: String?
    public var todoID: String?
    public var firstPrompt: String?
    public init(name: String, repoPath: String? = nil, todoID: String? = nil, firstPrompt: String? = nil) {
        self.name = name; self.repoPath = repoPath; self.todoID = todoID; self.firstPrompt = firstPrompt
    }
}

extension ShellModel {
    /// Hover ▶ / right-click / ⌘↩ on a todo: the sheet opens prefilled; nothing starts unless the checkbox is ticked.
    public func startTodoAsProject(_ todoID: String) {
        guard newProjectSheet == nil, let todo = findTodo(todoID) else { return }
        let tagged = todo.repoId.flatMap { try? store?.repo(id: $0) }?.path
        let repoPath = tagged ?? shownProject?.repo.path
        let prefill = NewProjectPrefill(name: Self.projectName(fromTodo: todo.text), repoPath: repoPath, todoID: todo.id, firstPrompt: todo.text)
        openNewProjectSheet(prefill: prefill, repoPath: repoPath)
    }

    /// First line-ish of the todo, whitespace collapsed, at most 60 characters ("…" when cut).
    static func projectName(fromTodo text: String, limit: Int = 60) -> String {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard flat.count > limit else { return flat }
        return String(flat.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Same as `startSession(agent:mode:)` plus a first prompt (Claude takes it as trailing argv; other adapters ignore it).
    public func startSession(agent: AgentID, mode: LaunchMode, prompt: String?) {
        guard viewedArchivedID == nil else { return }
        if unsafeToStartSessions { select(tab: .project); return }
        guard let m = manager, let pid = selectedProjectID, let id = m.newSession(projectId: pid, agent: agent, mode: mode, prompt: prompt) else { return }
        syncTabs()
        select(tab: .session(id))
    }
}
