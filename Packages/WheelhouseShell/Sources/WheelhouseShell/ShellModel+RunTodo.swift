import Foundation
import WheelhouseCore
import WheelhouseAgents
import WheelhouseUI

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
    // MARK: run todo (hover ▶, right-click "Run todo", ⌘↩ on a selected todo)
    /// Linked to a live project: select it and open the agent picker with the todo text as the first prompt.
    /// Linked to an archived project: resume it instead (no sessions in archived projects). Not linked: ask which project.
    public func runTodo(_ todoID: String) {
        guard let todo = findTodo(todoID) else { return }
        guard let pid = todo.projectId, let project = (try? store?.project(id: pid)) ?? nil else { runPickerTodoID = todoID; return }
        if project.status == .archived { Task { await resumeProject(id: pid) }; return }
        runLinked(todo, projectID: pid)
    }
    /// Picked in "Run in which project?": link the todo, then the linked flow.
    public func runTodo(_ todoID: String, in projectID: String) {
        runPickerTodoID = nil
        guard findTodo(todoID) != nil else { return }
        setTodoProject(todoID, projectID: projectID)
        runTodo(todoID)   // re-reads the project: an archived one is resumed, never given a session
    }
    private func runLinked(_ todo: Todo, projectID: String) {
        select(projectID: projectID); select(tab: .project)
        openAgentPicker(firstPrompt: todo.text)
    }

    /// Project info for a todo's chip: live names come from the sidebar snapshot, archived ones from the store.
    func todoProjectInfo(_ t: Todo) -> (name: String, archived: Bool)? {
        guard let pid = t.projectId else { return nil }
        if let row = snapshot.groups.flatMap(\.live).first(where: { $0.id == pid }) { return (row.project.name, false) }
        guard let p = (try? store?.project(id: pid)) ?? nil else { return nil }
        return (p.name, p.status == .archived)
    }
    /// Repos with their live projects, for the two-level project picker.
    public var todoPickerGroups: [ProjectPickerGroup] {
        snapshot.groups.map { g in ProjectPickerGroup(id: g.id, name: g.repo.name, projects: g.live.filter { !$0.project.isThrowaway }.map { TodoProjectChoice(id: $0.id, name: $0.project.name) }) }
    }

    // MARK: new project from a todo
    /// "New project…" in a picker / the sheet path of ▶ for an unlinked todo: opens the sheet prefilled; nothing starts unless the checkbox is ticked.
    /// `repoID` (picked in "New project in <repo>") wins over the todo's repo tag, which wins over the selected project's repo.
    func startTodoAsProject(_ todoID: String, repoID: String? = nil) {
        runPickerTodoID = nil
        guard newProjectSheet == nil, let todo = findTodo(todoID) else { return }
        let picked = repoID.flatMap { id in snapshot.groups.first { $0.id == id }?.repo.path }
        let tagged = todo.repoId.flatMap { try? store?.repo(id: $0) }?.path
        let repoPath = picked ?? tagged ?? shownProject?.repo.path
        let prefill = NewProjectPrefill(name: Self.projectName(fromTodo: todo.text), repoPath: repoPath, todoID: todo.id, firstPrompt: todo.text)
        openNewProjectSheet(prefill: prefill, repoPath: repoPath)
    }
    /// Add-row chip "New project…": the draft is saved as a todo first (so it can be linked after creation); an empty draft just opens the sheet.
    func newProject(forDraft text: String, repoID: String?) {
        guard newProjectSheet == nil else { return }
        if let cleaned = TodoAddRow.cleaned(text), let store,
           let todo = try? store.addTodo(text: cleaned, repoId: repoID, projectId: nil, now: Int(Date().timeIntervalSince1970)) {
            refresh(); startTodoAsProject(todo.id, repoID: repoID); return
        }
        openNewProjectSheet(prefill: nil, repoPath: repoID.flatMap { id in snapshot.groups.first { $0.id == id }?.repo.path })
    }

    /// First line-ish of the todo, whitespace collapsed, at most 60 characters ("…" when cut).
    static func projectName(fromTodo text: String, limit: Int = 60) -> String {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard flat.count > limit else { return flat }
        return String(flat.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Same as `startSession(agent:mode:)` plus a first prompt (Claude, Codex and Pi take it as a trailing argv; adapters without one ignore it).
    public func startSession(agent: AgentID, mode: LaunchMode, prompt: String?) {
        guard viewedArchivedID == nil else { return }
        if unsafeToStartSessions { select(tab: .project); return }
        guard let m = manager, let pid = selectedProjectID, let id = m.newSession(projectId: pid, agent: agent, mode: mode, prompt: prompt) else { return }
        syncTabs()
        select(tab: .session(id))
    }
}
