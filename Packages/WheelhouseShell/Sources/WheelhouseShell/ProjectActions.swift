import SwiftUI
import WheelhouseCore

/// Everything the project view shows, as a plain value (no store or service reference).
struct ProjectViewData {
    var overview: ProjectOverview
    var inspection: ProjectInspection?
    var pullRequests: PullRequestResult?
    var now: Int
    var calendar: Calendar
    var runStates: [String: SessionState] = [:]   // open sessions only
    var isArchived: Bool
    var defaultBranch: String? = nil               // "Recreate from <default>"
    var error: String? = nil                       // typed failure of the last health action
}

/// The only way the project view talks out.
struct ProjectActions {
    var agents: [AgentID] = [.claude]
    var onNewSession: @MainActor (AgentID) -> Void = { _ in }
    var onResumeLast: @MainActor () -> Void = {}
    var onResumeProject: @MainActor () -> Void = {}
    var onOpenSession: @MainActor (String) -> Void = { _ in }
    var onOpenDoc: @MainActor (DocLink) -> Void = { _ in }
    var onRename: @MainActor (String) -> Void = { _ in }
    var onArchive: @MainActor () -> Void = {}
    var onRecreateWorktree: @MainActor () -> Void = {}
    var onLocateRepo: @MainActor () -> Void = {}
    var onDeleteWorktree: @MainActor (_ deleteBranch: Bool) -> Void = { _ in }
    var onAddTodo: @MainActor (String) -> Void = { _ in }
    var onToggleTodo: @MainActor (String) -> Void = { _ in }
    var onMoveSession: @MainActor (String) -> Void = { _ in }   // M-T: "Move to project…" (throwaway cards only)
    // M4b: session removal
    var onRemoveSession: @MainActor (String) -> Void = { _ in }
    var onClearEmptySessions: @MainActor () -> Void = {}
    var emptySessionCount: @MainActor () -> Int = { 0 }   // asked on demand: one query per session
}

extension ShellModel {
    var projectViewData: ProjectViewData? {
        guard let o = overview else { return nil }
        var runs: [String: SessionState] = [:]
        for s in o.days.flatMap(\.sessions) where s.endedAt == nil { runs[s.id] = manager?.sessions[s.id]?.state ?? s.state }
        return ProjectViewData(overview: o, inspection: inspection, pullRequests: pullRequests, now: now, calendar: .current, runStates: runs,
                               isArchived: o.project.status == .archived, defaultBranch: defaultBranchName, error: projectError)
    }

    var projectActions: ProjectActions {
        var a = ProjectActions()
        #if DEBUG
        a.agents = [.claude, .other]
        #endif
        a.onNewSession = { _ in self.openAgentPicker() }   // the picker chooses the agent
        a.onResumeLast = { self.resumeLast() }
        a.onResumeProject = { if let id = self.shownProject?.project.id { Task { await self.resumeProject(id: id) } } }
        a.onOpenSession = { self.openSession($0) }
        a.onOpenDoc = { self.openDoc($0) }
        a.onRename = { self.renameShown($0) }
        a.onArchive = { self.archiveShownProject(confirmed: false) }
        a.onRecreateWorktree = { Task { await self.recreateWorktree() } }
        a.onLocateRepo = { Task { await self.locateRepo() } }
        a.onDeleteWorktree = { b in Task { await self.deleteWorktree(deleteBranch: b) } }
        a.onAddTodo = { self.addTodo(text: $0, linkToShown: true) }
        a.onToggleTodo = { self.toggleTodo($0) }
        a.onMoveSession = { self.requestMove(sessionID: $0) }
        a.onRemoveSession = { self.removeSession($0) }
        a.onClearEmptySessions = { self.clearEmptySessions() }
        a.emptySessionCount = { self.emptySessionCount() }
        return a
    }
}
