import Foundation
import AppKit
import Observation
import WheelhouseCore
import os

private let log = Logger(subsystem: "app.wheelhouse", category: "commandbar")

/// Caches and bookkeeping for the bar (an extension cannot store). Archived projects and closed sessions are read off the open path.
@MainActor final class CommandBarSupport {
    var archived: [IndexedProject] = []
    var closed: [SessionIndexRow] = []
    var cacheKey = ""
    var archiveWasOpen = false
    var loadTask: Task<Void, Never>?
}

extension ShellModel {
    public var commandBarOpen: Bool { commandBarPresenter?.isVisible ?? false }

    /// ⌘K: a toggle. Ignored while a sheet is up. Opening only resets the model and runs the pure engine on the kept-current context: no I/O.
    public func openCommandBar() {
        lastCommand = "commandBar"
        if commandBarOpen { commandBarPresenter?.dismiss(restoreFocus: true); return }
        guard !modalOpen, let presenter = commandBarPresenter else { return }
        commandBar.onOpenBegin?()
        refreshCommandBarContext()
        commandBar.open()
        presenter.present(model: commandBar)
    }
    public func closeCommandBar(restoreFocus: Bool = true) { commandBarPresenter?.dismiss(restoreFocus: restoreFocus) }

    // MARK: context
    /// Builds the context and re-arms observation: any change to what the context reads schedules ONE rebuild on the next runloop turn.
    func startCommandBarTracking() {
        commandBar.onBeep = { NSSound.beep() }
        commandBar.onCommand = { [weak self] in self?.runCommandBar($0) ?? false }
        trackCommandBar()
    }
    private func trackCommandBar() {
        let ctx = withObservationTracking { buildCommandBarContext() } onChange: { [weak self] in
            Task { @MainActor in self?.commandBarInputsChanged() }
        }
        if commandBar.context != ctx { commandBar.context = ctx }
    }
    private func commandBarInputsChanged() {
        let key = snapshot.groups.map { "\($0.id):\($0.archivedCount):" + $0.live.map(\.id).joined(separator: ",") }.joined(separator: "|")
        let archiveClosed = commandBarSupport.archiveWasOpen && !archiveViewOpen
        commandBarSupport.archiveWasOpen = archiveViewOpen
        if key != commandBarSupport.cacheKey || archiveClosed { commandBarSupport.cacheKey = key; reloadCommandBarCaches() }
        trackCommandBar()
    }
    /// Rebuilds now (used on open so the context is never a turn behind). No store access.
    func refreshCommandBarContext() { let c = buildCommandBarContext(); if commandBar.context != c { commandBar.context = c } }

    func buildCommandBarContext() -> CommandBarContext {
        _ = archiveViewOpen   // tracked: closing the Archive view reloads the caches
        var live: [IndexedProject] = []
        var names: [String: String] = [:]
        for g in snapshot.groups {
            for r in g.live {
                names[r.id] = r.project.name
                live.append(IndexedProject(id: r.id, name: r.project.name, repoName: g.repo.name, repoPath: g.repo.path, state: r.state,
                                           needsCount: r.needsCount, lastActiveAt: r.project.lastActiveAt))
                live[live.count - 1].isThrowaway = r.project.isThrowaway
            }
        }
        // open sessions are always fresh (in memory); closed ones come from the cache, minus anything the manager tracks
        let tracked = manager?.sessions ?? [:]
        let open = tracked.values.filter { $0.parentSessionId == nil }.compactMap { s -> IndexedSession? in
            names[s.projectId].map { IndexedSession(id: s.id, projectId: s.projectId, projectName: $0, title: s.title, agent: s.agent, state: s.state,
                                                    open: s.endedAt == nil, lastEventAt: s.lastEventAt ?? s.startedAt) }
        }
        let closed = commandBarSupport.closed.filter { tracked[$0.id] == nil && names[$0.projectId] != nil }.map {
            IndexedSession(id: $0.id, projectId: $0.projectId, projectName: names[$0.projectId] ?? $0.projectName, title: $0.title, agent: $0.agent,
                           state: $0.state, open: false, lastEventAt: $0.lastEventAt)
        }
        let sessions = (open + closed).sorted { $0.id < $1.id }
        let counts = Dictionary(grouping: sessions, by: \.projectId).mapValues(\.count)
        live = live.map { var p = $0; p.sessionCount = counts[p.id] ?? 0; return p }
        let selected = viewedArchivedID == nil ? live.first { $0.id == selectedProjectID } : nil
        let block: String? = manager == nil ? "Sessions are unavailable" : (viewedArchivedID != nil ? "Resume the project first"
                              : (unsafeToStartSessions ? "Fix the project folder first" : nil))
        return CommandBarContext(needsYou: needsYouRows, live: live, archived: commandBarSupport.archived, sessions: sessions, selected: selected,
                                 agents: installedAgents == nil ? nil : pickerAgents, sessionBlock: block, now: now, canCreateProject: projectService != nil)
    }

    // MARK: caches (archived projects, closed sessions)
    /// On attach and whenever the live/archived project set changes (archive, resume, new project), on app activation and when the Archive view closes.
    /// The read runs off the main actor; the context is rebuilt when it lands.
    public func reloadCommandBarCaches() {
        guard let store else { return }
        commandBarSupport.loadTask?.cancel()
        commandBarSupport.loadTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) { () -> ([ArchivedRow], [SessionIndexRow])? in
                guard let a = try? store.archivedProjects(search: ""), let s = try? store.indexSessions(limitPerProject: 20) else { return nil }
                return (a, s)
            }.value
            guard !Task.isCancelled, let self else { return }
            guard let (rows, sessions) = loaded else { log.error("command bar cache reload failed"); return }
            applyCommandBarCaches(archived: rows, closed: sessions)
        }
    }
    /// Synchronous variant for tests and for callers that already hold the rows.
    func applyCommandBarCaches(archived rows: [ArchivedRow], closed: [SessionIndexRow]) {
        commandBarSupport.archived = rows.map { IndexedProject(id: $0.id, name: $0.name, repoName: $0.repoName, lastActiveAt: $0.lastActiveAt, archived: true, sessionCount: $0.sessionCount) }
        commandBarSupport.closed = closed
        refreshCommandBarContext()
    }
}
