import SwiftUI
import Observation
import os
import WheelhouseCore
import WheelhouseAgents
import WheelhouseTerminal

private let log = Logger(subsystem: "app.wheelhouse", category: "sessions")

/// What SessionManager needs from the terminal layer (faked in tests).
@MainActor public protocol TerminalBackend: AnyObject {
    /// Starts the process; `onExit` gets the exit code when known (nil = surface closed without one).
    func start(id: String, launch: TerminalLaunch, onExit: @escaping (Int32?) -> Void)
    func release(id: String)
    func focus(id: String)
    /// The terminal that currently has keyboard focus, if any (dock shells are "dock:…").
    func focusedID() -> String?
    func terminalView(id: String) -> AnyView
    func shellView(id: String, cwd: String?) -> AnyView
}

public extension TerminalBackend {
    func focusedID() -> String? { nil }
    func apply(theme: TerminalTheme) {}
}

/// Creates, launches, resumes and closes agent sessions; owns the live/not-running split and hook bookkeeping.
@MainActor @Observable
public final class SessionManager {
    public private(set) var sessions: [String: Session] = [:]   // open sessions + ones that ended this run (until closed)
    public private(set) var running: Set<String> = []
    public private(set) var hooksSeen: Set<String> = []
    public private(set) var hooksMissing: Set<String> = []     // Claude sessions with no hook event after `hookGrace`
    public private(set) var bypass: Set<String> = []          // sessions started in bypass-permissions mode (shown on the tab)
    public private(set) var hookEvents = 0                     // every push from wheelhoused; the hooks sheet's Verify watches it
    @ObservationIgnored let store: WheelhouseStore
    @ObservationIgnored private var ticker: Task<Void, Never>?
    /// Absolute CLI paths from `AgentInstalls`. The terminal runs the command without the user's login PATH (a Dock launch has /usr/bin:/bin only), so a bare `claude` exits 127 at once.
    var agentPaths: [AgentID: String] = [:]
    var quickLookup: (String) -> String? = { _ in nil }   // the app sets AgentInstalls.quickPath; off by default so tests don't see this machine's installs
    @ObservationIgnored let backend: TerminalBackend
    @ObservationIgnored private let socketPath: String
    @ObservationIgnored private let adapter: (AgentID) -> AgentAdapter?
    @ObservationIgnored private let now: () -> Int
    @ObservationIgnored private let newID: () -> String
    @ObservationIgnored private let hookGrace: Duration

    public init(store: WheelhouseStore, backend: TerminalBackend, socketPath: String,
                adapter: @escaping (AgentID) -> AgentAdapter? = { AgentRegistry.adapter(for: $0) },
                now: @escaping () -> Int = { Int(Date().timeIntervalSince1970) },
                newID: @escaping () -> String = { UUID().uuidString }, hookGrace: Duration = .seconds(15)) {
        self.store = store; self.backend = backend; self.socketPath = socketPath
        self.adapter = adapter; self.now = now; self.newID = newID; self.hookGrace = hookGrace
    }

    // MARK: queries
    public func tabs(for projectId: String) -> [Session] {
        sessions.values.filter { $0.projectId == projectId }.sorted { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }
    }
    func paneSessions() -> [PaneSession] {
        sessions.values.map { s in
            PaneSession(id: s.id, agent: s.agent, title: s.title, state: s.state, parentSessionId: s.parentSessionId,
                        run: running.contains(s.id) ? .running : (s.endedAt != nil ? .ended : .notRunning),
                        bypass: bypass.contains(s.id) && running.contains(s.id))
        }
    }

    // MARK: lifecycle
    /// App launch: nothing is running yet, so every open session is idle and listed as "Not running".
    public func start(projectIds: [String]) {
        // /rename and the like change the transcript without any hook firing, so also poll (cheap: one mapped search per running session).
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self else { return }
                await self.refreshTitles()
            }
        }
        do {
            try store.markAllOpenSessionsDetached(at: now())
            for pid in projectIds { for s in try store.openSessions(projectId: pid) { sessions[s.id] = s } }
        } catch { log.error("start failed: \(error.localizedDescription, privacy: .public)") }
    }
    /// Re-reads tracked sessions (state/title are written by wheelhoused in another process).
    public func refresh() {
        for id in Array(sessions.keys) {
            guard var s = (try? store.session(id: id)) ?? nil else { continue }
            sessions[id] = s
        }
    }
    /// The agent's own name (/rename) wins. The transcript search runs off the main actor; only the result is applied here.
    func refreshTitles() async {
        // Re-read rows first: wheelhoused writes agent_session_id in another process, so the cached copy may lack it.
        let fresh = running.compactMap { id in (try? store.session(id: id)) ?? nil }
        for s in fresh where sessions[s.id] != nil { sessions[s.id]?.agentSessionId = s.agentSessionId }
        let jobs = fresh.compactMap { s in adapter(s.agent).map { (s, $0) } }
        let withId = fresh.filter { $0.agentSessionId?.isEmpty == false }.count
        guard !jobs.isEmpty else { return }   // nothing running: nothing to log
        let found = await Task.detached(priority: .utility) { jobs.compactMap { s, a in a.sessionTitle(for: s).map { (s.id, $0) } } }.value
        var changed = 0
        for (id, t) in found where sessions[id] != nil && sessions[id]?.title != t {
            try? store.setSessionTitle(id: id, t); sessions[id]?.title = t; changed += 1
        }
        log.notice("title poll: running=\(self.running.count) withId=\(withId) changed=\(changed)")
    }

    @discardableResult
    public func newSession(projectId: String, agent: AgentID, mode: LaunchMode = .normal, prompt: String? = nil) -> String? {
        guard adapter(agent) != nil else { return nil }
        do {
            guard let p = try store.project(id: projectId), let r = try store.repo(id: p.repoId) else { return nil }
            let n = try store.openSessions(projectId: projectId).count + 1
            let s = Session(id: newID(), projectId: projectId, agent: agent, title: "\(Self.titleBase(agent)) \(n)",
                            cwd: p.isThrowaway ? r.path : (p.worktreePath ?? r.path), startedAt: now())
            try store.insert(s)
            sessions[s.id] = s
            if mode == .bypassPermissions { bypass.insert(s.id) }   // this run only: a resume starts with normal prompts
            launch(s) { $0.launchCommand(for: s, wheelhouseEnv: env(s), mode: mode, prompt: prompt) }
            return s.id
        } catch { log.error("newSession failed: \(error.localizedDescription, privacy: .public)"); return nil }
    }

    public func resume(sessionId id: String) {
        guard !running.contains(id) else { return }
        bypass.remove(id)   // a resume starts with normal prompts
        do {
            try store.reopenSession(id: id, at: now())
            guard let s = try store.session(id: id), adapter(s.agent) != nil else { return }
            sessions[id] = s
            launch(s) { ($0.canResume(s) ? $0.resumeCommand(for: s, wheelhouseEnv: env(s)) : nil) ?? $0.launchCommand(for: s, wheelhouseEnv: env(s)) }
        } catch { log.error("resume failed: \(error.localizedDescription, privacy: .public)") }
    }

    /// Closes the tab: kills a running process and ends the row (an already-ended row keeps its end state).
    public func close(sessionId id: String) {
        if running.remove(id) != nil { backend.release(id: id) }
        if (try? store.deleteSessionIfEmpty(id: id)) == true { /* hooks worked, never got a prompt: discarded atomically */ }
        else if let s = sessions[id], s.endedAt == nil { try? store.endSession(id: id, state: .idle, at: now()) }
        sessions[id] = nil; hooksMissing.remove(id); bypass.remove(id)
    }

    /// Hard delete (after UI confirmation): kills the terminal, removes the row, its events, approvals and children.
    public func remove(sessionId id: String) {
        let tree = (try? store.descendantSessionIds(of: id)) ?? [id]
        for t in tree where running.remove(t) != nil { backend.release(id: t) }   // children's terminals too
        do { try store.deleteSession(id: id) } catch { log.error("remove failed: \(error.localizedDescription, privacy: .public)") }
        for child in sessions.values.filter({ $0.parentSessionId == id }).map(\.id) { sessions[child] = nil; running.remove(child); bypass.remove(child); hooksMissing.remove(child) }
        sessions[id] = nil; hooksMissing.remove(id); bypass.remove(id)
    }

    /// "Clear empty sessions": ended, never prompted, and not a tab this run still shows.
    @discardableResult public func clearEmpty(projectId: String?) -> Int {
        let n = (try? store.clearEmptySessions(projectId: projectId, excluding: Set(sessions.keys))) ?? 0
        refresh(); return n
    }

    /// ⇧⌘T: brings back the project's most recently closed session.
    @discardableResult public func reopenLastClosed(projectId: String) -> String? {
        guard let s = (try? store.lastClosedSession(projectId: projectId)) ?? nil else { return nil }
        resume(sessionId: s.id)
        return sessions[s.id] == nil ? nil : s.id
    }

    /// A push from wheelhoused (every one counts as proof that hooks work).
    public func noteHook(sessionId: String?) {
        hookEvents += 1
        if let id = sessionId { hooksSeen.insert(id); hooksMissing.remove(id) }
    }
    public func focusedTerminalID() -> String? { backend.focusedID() }
    public func focus(sessionId: String) { if running.contains(sessionId) { backend.focus(id: sessionId) } }

    // MARK: internals
    static func titleBase(_ a: AgentID) -> String { a == .claude ? "Claude Code" : a == .other ? "Fake agent" : a.rawValue.capitalized }
    private func env(_ s: Session) -> [String: String] { ["WHEELHOUSE_SESSION_ID": s.id, "WHEELHOUSE_SOCKET": socketPath] }

    private func launch(_ s: Session, _ spec: (AgentAdapter) -> LaunchSpec?) {
        guard let a = adapter(s.agent), var spec = spec(a) else { return }
        if let name = spec.argv.first, !name.hasPrefix("/"), let p = agentPaths[s.agent] ?? quickLookup(name) { spec.argv[0] = p }   // ponytail: before detection ends only the common dirs are searched
        let id = s.id
        backend.start(id: id, launch: TerminalLaunch(command: spec.commandLine, cwd: spec.cwd, env: spec.env)) { [weak self] code in
            MainActor.assumeIsolated { self?.exited(id, code: code) }
        }
        running.insert(id)
        guard s.agent == .claude else { return }
        Task { [weak self, hookGrace] in
            try? await Task.sleep(for: hookGrace)
            guard let self, running.contains(id), !hooksSeen.contains(id) else { return }
            hooksMissing.insert(id)
        }
    }

    /// Child exit: non-zero → error, else idle. ghostty cannot report exit codes on macOS (login wrapper), so an
    /// `.error` that wheelhoused already stored from SessionEnd(error) is kept too. The tab stays with a "Session ended" placeholder.
    func exited(_ id: String, code: Int32?) {
        guard running.remove(id) != nil else { return }
        bypass.remove(id)
        do {
            let stored = try store.session(id: id)?.state
            let failed = (code ?? 0) != 0 || stored == .error
            try store.endSession(id: id, state: failed ? .error : .idle, at: now())
            if let s = try store.session(id: id) { sessions[id] = s }
        } catch { log.error("endSession failed: \(error.localizedDescription, privacy: .public)") }
        backend.release(id: id)
    }
}
