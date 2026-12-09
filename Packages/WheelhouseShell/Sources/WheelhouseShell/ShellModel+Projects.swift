import SwiftUI
import WheelhouseCore
import os

private let log = Logger(subsystem: "app.wheelhouse", category: "projects")

public struct ArchiveConfirm: Equatable, Sendable { public var projectID: String, name: String, openCount: Int }

extension ShellModel {
    /// App wiring: store + git + optional gh + folder picker.
    public func attach(store: WheelhouseStore, git: any GitWorktree, pullRequests: any PullRequestSource = GhPullRequestSource(),
                       folderPicker: (any FolderPicking)? = nil) {
        self.git = git; pullRequestSource = pullRequests; self.folderPicker = folderPicker
        projectService = ProjectService(store: store, git: git)
        attach(store: store)
    }

    // MARK: shown project
    /// The archived project being viewed, else the selected live one (title bar and status bar read this).
    public var shownProject: (repo: Repo, project: Project)? {
        if let id = viewedArchivedID { return overview.flatMap { $0.project.id == id ? ($0.repo, $0.project) : nil } }
        return selectedProject.map { ($0.repo, $0.row.project) }
    }
    public var unsafeToStartSessions: Bool { inspection.map { $0.status.health != .ok } ?? false }

    /// DB only, cheap: runs on every refresh.
    func rebuildOverview() {
        guard let store, let id = viewedArchivedID ?? selectedProjectID else { overview = nil; return }
        let o = (try? store.projectOverview(id: id, now: now, calendar: .current)) ?? nil
        if o != overview { overview = o }
    }
    /// Selection changed: overview now, git inspection and PRs in the background.
    func reloadProjectData() {
        rebuildOverview()
        inspection = nil; pullRequests = nil; projectError = nil; defaultBranchName = nil
        loadInspection()
    }
    /// Spawns git (status + gh): selection, app activation, resume, recreate. Never per wheelhoused push.
    public func loadInspection() {
        inspectionTask?.cancel()
        guard let svc = projectService, let shown = shownProject else { return }
        let id = shown.project.id, repo = shown.repo.path, branch = shown.project.branch
        if shown.project.isThrowaway { loadThrowawayCheckout(repoID: shown.repo.id) }   // picker chip data: selection and app activation
        let git = git, source = pullRequestSource
        inspectionTask = Task { [weak self] in
            let insp = try? await svc.inspect(projectId: id)
            guard !Task.isCancelled, let self, self.shownProject?.project.id == id else { return }
            if insp != self.inspection { self.inspection = insp }
            if insp?.status.health == .branchMissing, let git {
                let d = (try? await git.inspectRepo(at: repo))?.defaultBranch
                if !Task.isCancelled { self.defaultBranchName = d }
            }
            let prs: PullRequestResult = if let source, let branch { await source.pullRequests(repoPath: repo, branch: branch) } else { .list([]) }
            guard !Task.isCancelled, self.shownProject?.project.id == id else { return }
            self.pullRequests = prs
        }
    }

    // MARK: new project
    public func newProject() { lastCommand = "newProject"; openNewProjectSheet(prefill: nil, repoPath: nil) }
    func openNewProjectSheet(prefill: NewProjectPrefill?, repoPath: String?) {
        guard newProjectSheet == nil, let svc = projectService, let git else { return }
        let repos = Array(((try? store?.repos()) ?? []).reversed())   // most recent first
        let pre = repoPath.map { p in repos.first { $0.path == p } ?? Repo(id: "", name: URL(fileURLWithPath: p).lastPathComponent, path: p, createdAt: 0) }
        let context = pre ?? shownProject?.repo   // a repo known from context skips the repo step (the sheet starts at Name)
        let m = NewProjectModel(service: svc, git: git, picker: folderPicker, knownRepos: repos, preselect: context ?? repos.first, prefill: prefill,
                                repoFromContext: context != nil)
        m.availableAgents = pickerAgents; m.agent = pickerAgents.first?.id
        newProjectSheet = m
    }
    func finishNewProject(_ p: Project) {
        let sheet = newProjectSheet
        newProjectSheet = nil
        refresh(); select(projectID: p.id); select(tab: .project)
        guard let sheet else { return }
        if let tid = sheet.prefill?.todoID { try? store?.setTodoProject(id: tid, projectId: p.id); refresh() }   // linked, stays open
        if let s = sheet.startSession { startSession(agent: s.agent, mode: s.mode, prompt: sheet.firstPrompt) }
    }

    // MARK: sessions from the project view
    public func resumeLast() { if let id = overview?.resumeTargetId { openSession(id) } }
    /// Open session: select its tab; closed session: relaunch through the manager, then select.
    public func openSession(_ id: String) {
        guard viewedArchivedID == nil, !unsafeToStartSessions, let m = manager else { return }
        if m.sessions[id]?.endedAt != nil || m.sessions[id] == nil { m.resume(sessionId: id) }
        syncTabs()
        guard m.sessions[id] != nil else { return }
        select(tab: .session(id))
    }

    // MARK: archive / resume
    // archiveShownProject / archiveProject / neighbor(of:): ShellModel+Archive.swift
    public func viewArchived(_ id: String) { viewedArchivedID = id; select(tab: .project) }

    public func resumeProject(id: String) async {
        guard let svc = projectService else { return }
        do {
            let insp = try await svc.resume(projectId: id)
            viewedArchivedID = nil
            refresh(); select(projectID: id)
            inspection = insp
            if insp.status.health == .ok { resumeLast() }
        } catch { projectError = Self.message(error) }
    }

    // MARK: health fixes
    public func recreateWorktree() async {
        guard let svc = projectService, let id = shownProject?.project.id else { return }
        projectError = nil
        do {
            let insp = try await svc.recreateWorktree(projectId: id)
            if shownProject?.project.id == id { inspection = insp }   // selection may have moved during the await
        } catch { if shownProject?.project.id == id { projectError = Self.message(error) } }
    }
    public func locateRepo() async {
        guard let svc = projectService, let picker = folderPicker, let shown = shownProject else { return }
        guard let url = await picker.pickFolder(message: "Locate \(shown.repo.name)") else { return }
        projectError = nil
        do { _ = try await svc.relocateRepo(repoId: shown.repo.id, to: url.path); refresh(); loadInspection() }
        catch { projectError = Self.message(error) }
    }
    public func deleteWorktree(deleteBranch: Bool) async {
        guard let svc = projectService, let id = shownProject?.project.id else { return }
        projectError = nil
        do { try await svc.removeWorktree(projectId: id, deleteBranch: deleteBranch); if shownProject?.project.id == id { loadInspection() } }
        catch { if shownProject?.project.id == id { projectError = Self.message(error) } }
    }
    public func renameShown(_ name: String) {
        guard let id = shownProject?.project.id else { return }
        do { try store?.renameProject(id: id, name: name); refresh() } catch { log.error("rename failed: \(String(describing: error), privacy: .public)") }
    }

    /// Header doc links: only an existing regular file opens (R4), as a reader-link origin.
    public func openDoc(_ d: DocLink) {
        guard let real = readerServices.probe.realpath(d.path), readerServices.probe.kind(atPath: real) == .regular else { return }
        openInReader(.file(path: real, line: nil, column: nil), origin: .readerLink)
    }

    static func message(_ e: Error) -> String {
        switch e {
        case let g as GitWorktreeError: g.message
        case ProjectError.savedFailed(let p): "The worktree was created at \(p) but the project couldn't be saved. Delete the folder or try again."
        case StoreError.duplicateRepoPath: "Another repository already uses that folder."
        case ProjectError.mustBeArchived: "Archive the project first."
        case ProjectError.reserved: "The main checkout can't be archived, renamed or removed from Wheelhouse."
        case ProjectError.notMainCheckout(let p): "\(p) is a linked worktree, not the repository's main checkout."
        case MoveSessionError.notInThrowaway, MoveSessionError.notTopLevel: "Only a top-level throwaway session can be moved."
        case MoveSessionError.wrongRepo: "Pick a project in the same repository."
        case MoveSessionError.targetNotLive, MoveSessionError.targetIsThrowaway: "Pick a live project."
        default: e.localizedDescription
        }
    }
}
