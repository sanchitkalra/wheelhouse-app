import Foundation
import WheelhouseCore
import os

private let log = Logger(subsystem: "app.wheelhouse", category: "projects")

// M4b: archive any live project, the Archive view, session removal, todo re-linking.
extension ShellModel {
    // MARK: archive
    /// Archive any live project (not only the shown one); asks first when sessions are open.
    public func archiveProject(id: String) { archive(id: id, confirmed: false) }
    /// ⌃⌘A: the selected live project.
    public func archiveSelectedProject() { if !archiveViewOpen, viewedArchivedID == nil, let id = selectedProjectID, !Throwaway.isThrowaway(projectID: id) { archiveProject(id: id) } }
    public func archiveShownProject(confirmed: Bool) {
        if confirmed, let c = archiveConfirm { archive(id: c.projectID, confirmed: true); return }   // the project that was confirmed, not whatever is shown now
        guard viewedArchivedID == nil, let id = shownProject?.project.id else { return }
        archive(id: id, confirmed: confirmed)
    }
    private func archive(id: String, confirmed: Bool) {
        guard let store, let svc = projectService, let row = snapshot.groups.flatMap(\.live).first(where: { $0.id == id }), !row.project.isThrowaway else { return }
        let open = (try? store.openSessions(projectId: id)) ?? []
        if !open.isEmpty && !confirmed { archiveConfirm = ArchiveConfirm(projectID: id, name: row.project.name, openCount: open.count); return }
        archiveConfirm = nil
        let wasSelected = selectedProjectID == id
        let next = neighbor(of: id)
        do { try svc.archive(projectId: id) } catch { projectError = Self.message(error); return }   // sessions stay open if archiving fails
        for s in open { manager?.close(sessionId: s.id) }
        refresh()
        if wasSelected { if let next { select(projectID: next) } else { selectedProjectID = nil } }
    }
    /// Same repo first (the row below, else above), else the first live project anywhere.
    func neighbor(of id: String) -> String? {
        let others = snapshot.groups.flatMap(\.live).filter { $0.id != id && !$0.project.isThrowaway }
        guard let g = snapshot.groups.first(where: { $0.live.contains { $0.id == id } }), let i = g.live.firstIndex(where: { $0.id == id }) else { return others.first?.id }
        let same = g.live.filter { $0.id != id }
        let real = same.filter { !$0.project.isThrowaway }
        let ri = g.live[..<i].filter { !$0.project.isThrowaway }.count   // position among real rows
        return real.indices.contains(ri) ? real[ri].id : (real.last?.id ?? others.first?.id)
    }

    // MARK: archive view
    /// The selection is untouched while the view is open, so esc simply returns to it.
    public func openArchiveView(repoID: String? = nil) { archiveScopeRepoID = repoID; archiveViewOpen = true }
    public func closeArchiveView() {
        guard archiveViewOpen else { return }
        archiveViewOpen = false; archiveScopeRepoID = nil
        focusSelectedTerminal()
    }
    public func archivedRows(search: String) -> [ArchivedRow] { (try? store?.archivedProjects(search: search)) ?? [] }
    /// Resume from the Archive view: back to a live project, view closed.
    public func resumeArchived(id: String) async {
        await resumeProject(id: id)
        if viewedArchivedID == nil { archiveViewOpen = false; archiveScopeRepoID = nil }
    }

    // MARK: session removal
    /// After the UI confirmed: hard delete (history included).
    public func removeSession(_ id: String) {
        if let manager { manager.remove(sessionId: id) }
        else { do { try store?.deleteSession(id: id) } catch { log.error("remove session failed: \(String(describing: error), privacy: .public)") } }
        refresh()
    }
    /// Ended sessions of the shown project that never got a prompt (what "Clear empty sessions" would delete).
    public func emptySessionCount() -> Int {
        guard let store, let o = overview else { return 0 }
        return o.days.flatMap(\.sessions).filter { $0.endedAt != nil && manager?.sessions[$0.id] == nil && ((try? store.isEmptySession(id: $0.id)) ?? false) }.count
    }
    public func clearEmptySessions() {
        guard let store, let id = shownProject?.project.id else { return }
        if let manager { manager.clearEmpty(projectId: id) }
        else { do { _ = try store.clearEmptySessions(projectId: id) } catch { log.error("clear empty failed: \(String(describing: error), privacy: .public)") } }
        refresh()
    }

    // MARK: todo projects
    public func setTodoProject(_ todoID: String, projectID: String?) {
        guard let store else { return }
        do { try store.setTodoProject(id: todoID, projectId: projectID); refresh() }
        catch { log.error("set todo project failed: \(String(describing: error), privacy: .public)") }
    }
}
