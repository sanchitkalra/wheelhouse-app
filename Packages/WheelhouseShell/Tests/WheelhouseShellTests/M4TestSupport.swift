import Testing
import SwiftUI
import Foundation
import WheelhouseCore
import WheelhouseAgents
import WheelhouseTerminal
@testable import WheelhouseShell

/// Records dock shell requests so tests can see which per-project shell ids the centre asked for.
@MainActor final class RecordingBackend: TerminalBackend {
    var started: [String] = [], released: [String] = []
    var shells: [(id: String, cwd: String?)] = []
    /// M5: what `focusedID()` answers ("s1" = an agent terminal, "dock:p1:1" = a dock shell) and which ids were asked to take focus.
    var focused: String?, focusCalls: [String] = []
    func focusedID() -> String? { focused }
    func start(id: String, launch: TerminalLaunch, onExit: @escaping (Int32?) -> Void) { started.append(id) }
    func release(id: String) { released.append(id) }
    func focus(id: String) { focusCalls.append(id) }
    func terminalView(id: String) -> AnyView { AnyView(EmptyView()) }
    func shellView(id: String, cwd: String?) -> AnyView { shells.append((id, cwd)); return AnyView(EmptyView()) }
}

/// Real ShellModel + in-memory store + FakeGitWorktree + RecordingBackend. No git, no panel, no network.
/// Repos: r1 /code/pay (p1, p2), r2 /code/web (p3). Worktrees /code/pay-b1, /code/pay-b2, /code/web-b3.
@MainActor final class ShellEnv {
    let store: WheelhouseStore
    let git = FakeGitWorktree()
    let backend = RecordingBackend()
    let picker = FakeFolderPicker()
    let model: ShellModel
    let manager: SessionManager
    let t0 = Int(Date().timeIntervalSince1970) - 100_000
    private let defaultsName = "wheelhouse.m4.\(UUID().uuidString)"

    init(prs: PullRequestResult = .list([])) throws {
        store = try WheelhouseStore(path: nil)
        try store.insert(Repo(id: "r1", name: "pay", path: "/code/pay", createdAt: t0))
        try store.insert(Repo(id: "r2", name: "web", path: "/code/web", createdAt: t0 + 1))
        try store.insert(Project(id: "p1", repoId: "r1", name: "One", branch: "b1", worktreePath: "/code/pay-b1", createdAt: t0, lastActiveAt: t0 + 30))
        try store.insert(Project(id: "p2", repoId: "r1", name: "Two", branch: "b2", worktreePath: "/code/pay-b2", createdAt: t0, lastActiveAt: t0 + 20))
        try store.insert(Project(id: "p3", repoId: "r2", name: "Three", branch: "b3", worktreePath: "/code/web-b3", createdAt: t0, lastActiveAt: t0 + 10))
        git.repos["/code/pay"] = RepoInfo(path: "/code/pay", name: "pay", currentBranch: "main", defaultBranch: "main")
        git.repos["/code/web"] = RepoInfo(path: "/code/web", name: "web", currentBranch: "main", defaultBranch: "main")
        git.branches["/code/pay"] = ["main", "b1", "b2"]
        git.branches["/code/web"] = ["main", "b3"]
        let d = UserDefaults(suiteName: defaultsName) ?? .standard
        d.removePersistentDomain(forName: defaultsName)
        model = ShellModel(defaults: d)
        model.attach(store: store, git: git, pullRequests: FakePullRequestSource(result: prs), folderPicker: picker)
        var n = 0
        manager = SessionManager(store: store, backend: backend, socketPath: "/tmp/h.sock",
                                 adapter: { _ in FakeAgentAdapter(environment: ["WHEELHOUSE_FAKE_AGENT": "/h/fake-agent"]) as AgentAdapter },
                                 now: { [t0] in t0 + 500 }, newID: { n += 1; return "s\(n)" })
        model.attach(manager: manager)
        model.select(projectID: "p1")
    }

    /// An open (or closed) session row for a project, tracked by the manager when open.
    @discardableResult func addSession(_ id: String, project: String = "p1", start: Int? = nil, end: Int? = nil, state: SessionState = .idle) throws -> Session {
        let s = Session(id: id, projectId: project, agent: .other, title: "T \(id)", cwd: "/x", state: state, startedAt: start ?? t0 + 40, endedAt: end, lastEventAt: start ?? t0 + 40)
        try store.insert(s)
        return s
    }
    /// Re-read store and let the manager pick up open sessions.
    func reload() { manager.start(projectIds: ["p1", "p2", "p3"]); model.refresh() }
    func setHealth(_ h: WorktreeHealth, project p: String = "p1") {
        let wt = ["p1": "/code/pay-b1", "p2": "/code/pay-b2", "p3": "/code/web-b3"][p] ?? ""
        git.statuses[wt] = WorktreeStatus(health: h)
    }
    func project(_ id: String) throws -> Project { try #require(try store.project(id: id)) }
    func loaded() async { await until { self.model.inspection != nil && self.model.pullRequests != nil } }
    func until(_ cond: @MainActor () -> Bool) async { await waitUntil(cond) }
}

/// Polls up to 3 s on the main actor (spawned tasks run on it too).
@MainActor func waitUntil(_ cond: @MainActor () -> Bool) async {
    for _ in 0..<300 { if cond() { return }; try? await Task.sleep(for: .milliseconds(10)) }
}
