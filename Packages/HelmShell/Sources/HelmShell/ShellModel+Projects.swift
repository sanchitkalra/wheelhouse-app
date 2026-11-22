import SwiftUI
import HelmCore
import os

private let log = Logger(subsystem: "app.helm", category: "projects")

public struct ArchiveConfirm: Equatable, Sendable { public var projectID: String, name: String, openCount: Int }

extension ShellModel {
    /// App wiring: store + git + optional gh + folder picker.
    public func attach(store: HelmStore, git: any GitWorktree, pullRequests: any PullRequestSource = GhPullRequestSource(),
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
    /// Spawns git (status + gh): selection, app activation, resume, recreate. Never per helmd push.
    public func loadInspection() {
        inspectionTask?.cancel()
        guard let svc = projectService, let shown = shownProject else { return }
        let id = shown.project.id, repo = shown.repo.path, branch = shown.project.branch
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
    public func newProject() {
        lastCommand = "newProject"
        guard newProjectSheet == nil, let svc = projectService, let git else { return }
        let repos = Array(((try? store?.repos()) ?? []).reversed())   // most recent first
        newProjectSheet = NewProjectModel(service: svc, git: git, picker: folderPicker, knownRepos: repos, preselect: shownProject?.repo ?? repos.first)
    }
    func finishNewProject(_ p: Project) {
        newProjectSheet = nil
        refresh(); select(projectID: p.id); select(tab: .project)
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
    public func archiveShownProject(confirmed: Bool) {
        guard viewedArchivedID == nil, let shown = shownProject, let store, let svc = projectService else { return }
        let id = confirmed ? (archiveConfirm?.projectID ?? shown.project.id) : shown.project.id   // the project that was confirmed, not whatever is shown now
        let open = (try? store.openSessions(projectId: id)) ?? []
        if !open.isEmpty && !confirmed { archiveConfirm = ArchiveConfirm(projectID: id, name: shown.project.name, openCount: open.count); return }
        archiveConfirm = nil
        let next = neighbor(of: id)
        do { try svc.archive(projectId: id) } catch { projectError = Self.message(error); return }   // sessions stay open if archiving fails
        for s in open { manager?.close(sessionId: s.id) }
        refresh()
        if let next { select(projectID: next) } else { selectedProjectID = nil }
    }
    /// Same repo first (the row below, else above), else the first live project anywhere.
    func neighbor(of id: String) -> String? {
        let others = snapshot.groups.flatMap(\.live).filter { $0.id != id }
        guard let g = snapshot.groups.first(where: { $0.live.contains { $0.id == id } }), let i = g.live.firstIndex(where: { $0.id == id }) else { return others.first?.id }
        let same = g.live.filter { $0.id != id }
        return same.indices.contains(i) ? same[i].id : (same.last?.id ?? others.first?.id)
    }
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

    public func openDoc(_ d: DocLink) { readerDocPath = d.path; setReader(open: true) }

    static func message(_ e: Error) -> String {
        switch e {
        case let g as GitWorktreeError: g.message
        case ProjectError.savedFailed(let p): "The worktree was created at \(p) but the project couldn't be saved. Delete the folder or try again."
        case StoreError.duplicateRepoPath: "Another repository already uses that folder."
        case ProjectError.mustBeArchived: "Archive the project first."
        default: e.localizedDescription
        }
    }
}
