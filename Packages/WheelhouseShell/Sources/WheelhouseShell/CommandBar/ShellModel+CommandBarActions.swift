import Foundation
import WheelhouseCore
import os

private let log = Logger(subsystem: "app.wheelhouse", category: "commandbar")

/// Executes what the bar asks for. Navigation closes the panel without restoring focus and focuses the target terminal instead.
extension ShellModel {
    @discardableResult func runCommandBar(_ c: CommandBarCommand) -> Bool {
        switch c {
        case .close(let restore): commandBarPresenter?.dismiss(restoreFocus: restore)
        case .review(let row):
            select(projectID: row.projectId)
            if manager?.sessions[row.id] != nil { select(tab: .session(row.id)) } else { focusSelectedTerminal() }
        case .approve(let id): return approvals.approve(id: id)   // false while arming / expired / gone: nothing is sent
        case .openInSplit(let id): openInSplit(sessionID: id)
        case .selectProject(let id): select(projectID: id); focusSelectedTerminal()
        case .resumeLast(let id): select(projectID: id); resumeLast()
        case .openSession(let id):
            if let pid = projectID(ofSession: id), pid != selectedProjectID { select(projectID: pid) }
            openSession(id)
        case .viewArchived(let id): viewArchived(id)
        case .resumeArchived(let id): Task { await resumeArchived(id: id) }
        case .addTodo(let text, let pid): addCommandBarTodo(text: text, projectID: pid)
        case .newProject(let pick): if pick { openNewProjectSheetAtRepoStep() } else { openNewProjectSheet(prefill: nil, repoPath: commandBar.context.selected?.repoPath) }
        case .startThrowaway(let agent, let bypass):
            guard let repo = shownProject?.repo else { return false }
            if bypass && pickerAgents.first(where: { $0.id == agent })?.supportsBypass != true { return true }   // never silently downgrade
            startThrowawaySession(repoID: repo.id, agent: agent, mode: bypass ? .bypassPermissions : .normal)
        case .startSession(let agent, let bypass): chooseAgent(agent, bypass: bypass)   // same semantics as the picker: bypass only where supported
        case .archiveProject(let id): archiveProject(id: id)
        case .openArchive: openArchiveView()
        case .setUpHooks: hooksSheetOpen = true
        case .manageApprovalRules: rulesSheetOpen = true
        }
        return true
    }

    private func projectID(ofSession id: String) -> String? {
        manager?.sessions[id]?.projectId ?? commandBar.context.sessions.first { $0.id == id }?.projectId
            ?? needsYouRows.first { $0.id == id }?.projectId ?? ((try? store?.session(id: id)) ?? nil)?.projectId
    }

    /// ⌘\ in the bar: show the session in the pane that is not the one being worked in (splitting first when needed).
    public func openInSplit(sessionID id: String) {
        guard let m = manager else { return }
        if let pid = projectID(ofSession: id), pid != selectedProjectID { select(projectID: pid) }
        if m.sessions[id] == nil || m.sessions[id]?.endedAt != nil { m.resume(sessionId: id) }
        syncTabs()
        guard center.tabs.contains(.session(id)) else { return }
        let origin = center.focusedPane
        let wasSplit = center.isSplit
        if !wasSplit { center.toggleSplit() }
        if center.isSplit { center.focusPane(wasSplit ? 1 - origin : 1) }
        select(tab: .session(id))
    }

    /// Todo from the bar: repo tag follows the project, source `command-bar`.
    func addCommandBarTodo(text: String, projectID: String?) {
        guard let store else { return }
        let repoID = projectID.flatMap { pid in snapshot.groups.first { $0.live.contains { $0.id == pid } }?.repo.id }
        do { try store.addTodo(text: text, repoId: repoID, projectId: projectID, source: "command-bar", now: Int(Date().timeIntervalSince1970)); refresh() }
        catch StoreError.emptyText { /* blank is ignored */ }
        catch { log.error("command bar todo failed: \(String(describing: error), privacy: .public)") }
    }

    /// ⌘↩ on "New project": the sheet at its repo step, nothing preselected.
    func openNewProjectSheetAtRepoStep() {
        guard newProjectSheet == nil, let svc = projectService, let git else { return }
        let repos = Array(((try? store?.repos()) ?? []).reversed())
        let m = NewProjectModel(service: svc, git: git, picker: folderPicker, knownRepos: repos, preselect: nil, prefill: nil, repoFromContext: false)
        m.availableAgents = pickerAgents; m.agent = pickerAgents.first?.id
        newProjectSheet = m
    }
}
