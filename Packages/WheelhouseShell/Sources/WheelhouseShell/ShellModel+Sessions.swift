import SwiftUI
import WheelhouseCore
import WheelhouseAgents
import WheelhouseTerminal
import WheelhouseUI

extension ShellModel {
    /// Turns on live sessions (the app, not snapshots): lists open sessions as "Not running" tabs. Call after `attach(store:)`.
    public func enableSessions(socketPath: String, backend: (any TerminalBackend)? = nil) {
        guard let store else { return }
        let m = SessionManager(store: store, backend: backend ?? HostBackend(), socketPath: socketPath)
        attach(manager: m)
        (m.backend as? HostBackend)?.host.linkHandler = self   // cmd-click on a terminal path/URL opens the reader
        m.quickLookup = { AgentInstalls.quickPath($0) }
        Task { let found = await AgentInstalls.detect(); installedAgents = found; m.agentPaths = found }
    }
    func attach(manager m: SessionManager) {
        manager = m
        m.start(projectIds: snapshot.groups.flatMap { $0.live.map(\.id) })
        syncTabs(selectFirst: true)
    }

    /// Project cwd: worktree, else the repo folder.
    public var selectedCwd: String? { selectedProject.map { $0.row.project.isThrowaway ? $0.repo.path : ($0.row.project.worktreePath ?? $0.repo.path) } }

    /// Centre tabs follow the selected project's sessions (other projects' terminals keep running, just hidden).
    func syncTabs(selectFirst: Bool = false) {
        guard let m = manager else { return }
        let ids = selectedProjectID.map { m.tabs(for: $0).map(\.id) } ?? []
        center.reconcile(sessionIDs: ids)
        if selectFirst, center.selected == .project, let first = ids.first { center.select(.session(first)) }
        selectedTab = center.selected
        focusTerminalUnlessFull()   // a store refresh must not end full mode (the needs-you badge relies on that)
    }

    /// ⌘T / `+` menu: new session in the selected project, tab selected and terminal focused.
    public func startSession(agent: AgentID, mode: LaunchMode = .normal) {
        guard viewedArchivedID == nil else { return }
        if unsafeToStartSessions { select(tab: .project); return }   // the banner explains the fix
        guard let m = manager, let pid = selectedProjectID, let id = m.newSession(projectId: pid, agent: agent, mode: mode) else { return }
        syncTabs()
        select(tab: .session(id))
    }
    func resumeSession(_ id: String) { manager?.resume(sessionId: id); focusSelectedTerminal() }
    func closeSession(_ tab: CenterTab) {
        guard case .session(let id) = tab else { return }
        manager?.close(sessionId: id)
        syncTabs()
    }

    func sendDock(_ k: DockCommand.Kind) {
        dockCommand = DockCommand(seq: dockCommand.seq + 1, kind: k)
    }
    /// Terminal colours/font come from the WheelhouseUI tokens (dark/light), not literals.
    public func applyTerminalTheme(_ t: Theme) {
        manager?.backend.apply(theme: TerminalTheme(fontFamily: Fonts.monoFamily, fontSize: Double(Fonts.size), background: t.terminal.hex,
                                                    foreground: t.text.hex, cursor: t.text.hex, selection: t.selected.hex))
    }
    var dockHasFocus: Bool { manager?.focusedTerminalID()?.hasPrefix("dock:") == true }

    /// ⌘`: jump between the agent and the dock shell (opens the dock when needed).
    public func toggleFocus() {
        if dockHasFocus { focusAgentNow(); return }
        if !layout.dockOpen { layout.dockOpen = true }
        dockFocusTick += 1
    }
    func focusAgentNow() { if let m = manager, case .session(let id) = center.selected { m.focus(sessionId: id) } }

    /// ⌘W: closes the focused dock shell, else the selected session tab (never the window or the app).
    public func closeCurrent() {
        if archiveViewOpen { closeArchiveView(); return }   // ⌘W closes the overlay, never a session hidden beneath it
        if dockHasFocus { sendDock(.close) } else { closeSession(center.selected) }
    }
    /// ⇧⌘T: reopen the project's most recently closed session.
    public func reopenClosedSession() {
        if dockHasFocus { sendDock(.reopen); return }   // the focused area decides: dock → last closed shell, agent → last closed session
        guard let m = manager, let pid = selectedProjectID, let id = m.reopenLastClosed(projectId: pid) else { return }
        syncTabs(); select(tab: .session(id))
    }

    /// Terminal takes keyboard focus after tab/pane changes (a beat later: the view may not be in a window yet).
    func focusSelectedTerminal() { leaveFull(); focusTerminalUnlessFull() }
    func focusTerminalUnlessFull() {
        guard !readerIsFull, let m = manager, case .session(let id) = center.selected else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            if case .session(id) = self.center.selected, !self.readerIsFull { m.focus(sessionId: id) }
        }
    }

    var hooksBannerVisible: Bool {
        if let m = manager, case .session(let id) = center.selected { return m.hooksMissing.contains(id) }
        return false
    }

    /// Centre-area callbacks wired to the session manager (empty defaults when sessions are off).
    var centerActions: CenterActions {
        var a = CenterActions()
        a.projectView = { [self] in
            if let d = projectViewData { AnyView(ProjectView(data: d, actions: projectActions)) }
            else { AnyView(ProjectEmptyView { self.newProject() }) }
        }
        guard let m = manager else { return a }
        a.terminal = { id in m.backend.terminalView(id: id) }
        a.dockTerminal = { shell, cwd in
            m.backend.shellView(id: "dock:\(self.selectedProjectID ?? ""):\(shell)", cwd: cwd)
        }
        a.onNewSession = { agent in self.startSession(agent: agent) }
        a.onOpenPicker = { self.openAgentPicker() }
        a.onResume = { id in self.resumeSession(id) }
        a.onCloseTab = { tab in self.closeSession(tab) }
        a.onDockEmpty = { self.focusSelectedTerminal() }
        a.onCloseShell = { shell in
            m.backend.release(id: "dock:\(self.selectedProjectID ?? ""):\(shell)") }
        a.focusShell = { shell in m.backend.focus(id: "dock:\(self.selectedProjectID ?? ""):\(shell)") }
        return a
    }
    var paneSessions: [PaneSession]? { manager?.paneSessions() }

    #if DEBUG
    /// Debug menu: a repo + project rooted at `folder` (cwd = folder, no worktree).
    public func addProject(fromFolder folder: URL) {
        guard let store else { return }
        let now = Int(Date().timeIntervalSince1970), path = folder.path, name = folder.lastPathComponent
        do {
            let existing = snapshot.groups.first { $0.repo.path == path }?.repo
            let repo = existing ?? Repo(id: UUID().uuidString, name: name, path: path, createdAt: now)
            if existing == nil { try store.insert(repo) }
            let p = Project(id: UUID().uuidString, repoId: repo.id, name: name, createdAt: now, lastActiveAt: now)
            try store.insert(p)
            refresh()
            select(projectID: p.id)
        } catch { NSLog("addProject failed: \(error)") }
    }
    #endif
}
