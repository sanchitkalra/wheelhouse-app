import Foundation
import WheelhouseCore
import WheelhouseAgents

public struct ThrowawayCheckout: Equatable, Sendable { public var repoID: String, path: String, status: WorktreeStatus
    public init(repoID: String, path: String, status: WorktreeStatus) { self.repoID = repoID; self.path = path; self.status = status } }
public struct MoveSessionRequest: Identifiable, Equatable, Sendable { public var id: String, title: String, repoName: String, repoPath: String   // id = session id
    public init(id: String, title: String, repoName: String, repoPath: String) { self.id = id; self.title = title; self.repoName = repoName; self.repoPath = repoPath } }

// docs/contracts/mt.md section 3: a throwaway is the repo's main checkout run as a special project.
extension ShellModel {
    public var throwawayContextRepo: Repo? { shownProject?.repo }
    public var pickerThrowawayRepoID: String? {
        agentPickerThrowawayRepoID ?? selectedProjectID.flatMap { Throwaway.repoID(ofThrowaway: $0) }
    }
    /// Nothing is written until an agent is chosen: cancelling leaves no row.
    public func openThrowawayPicker(repoID: String? = nil) {
        guard let repo = repoID ?? throwawayContextRepo?.id else { return }
        guard manager != nil, newProjectSheet == nil, !hooksSheetOpen, !agentPickerOpen else { return }
        agentPickerThrowawayRepoID = repo
        agentPickerOpen = true
        loadThrowawayCheckout(repoID: repo)
    }
    public func startThrowawaySession(repoID: String, agent: AgentID, mode: LaunchMode) {
        guard let svc = projectService else { return }
        Task { @MainActor in
            do {
                let p = try await svc.ensureThrowaway(repoId: repoID)
                refresh()
                select(projectID: p.id)
                // not startSession: its unsafe-checkout gate reads the previous project's inspection; this one is read-only anyway
                guard let m = manager, let id = m.newSession(projectId: p.id, agent: agent, mode: mode) else { projectError = "Couldn't start the session."; return }
                syncTabs()
                select(tab: .session(id))
            } catch { projectError = Self.message(error) }
        }
    }
    /// Branch and dirty flag for the chip (never blocks anything).
    public func loadThrowawayCheckout(repoID: String) {
        guard let svc = projectService, let path = snapshot.groups.first(where: { $0.id == repoID })?.repo.path else { return }
        checkoutTask?.cancel()   // a newer selection supersedes the previous read
        checkoutTask = Task { @MainActor in
            let status = await svc.mainCheckoutStatus(repoId: repoID)
            if Task.isCancelled { return }
            throwawayCheckout = ThrowawayCheckout(repoID: repoID, path: path, status: status)
        }
    }
    public func requestMove(sessionID: String) {
        guard let s = manager?.sessions[sessionID], Throwaway.isThrowaway(projectID: s.projectId), s.parentSessionId == nil,
              let repo = snapshot.groups.first(where: { $0.live.contains { $0.id == s.projectId } })?.repo else { return }
        movePicker = MoveSessionRequest(id: sessionID, title: s.title, repoName: repo.name, repoPath: repo.path)
    }
    public func move(sessionID: String, toProject: String) {
        guard let store else { return }
        movePicker = nil
        do { try store.moveSession(id: sessionID, toProject: toProject, now: Int(Date().timeIntervalSince1970)) }
        catch { projectError = Self.message(error); return }
        refresh()   // manager re-reads the row (new project id); syncTabs drops the tab from the throwaway view
    }
}
