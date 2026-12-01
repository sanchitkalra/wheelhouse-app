import Foundation

/// Session state; shape AND colour are chosen in WheelhouseUI. Priority: waiting > error > working > done > idle.
public enum SessionState: String, Codable, Sendable, CaseIterable {
    case idle, done, working, error, waiting
    public var priority: Int { switch self { case .idle: 0; case .done: 1; case .working: 2; case .error: 3; case .waiting: 4 } }
    public static func summary(_ s: [SessionState]) -> SessionState { s.max { $0.priority < $1.priority } ?? .idle }
}

public enum AgentID: String, Codable, Sendable { case claude, codex, pi, other }
public enum ProjectStatus: String, Codable, Sendable { case live, archived }

// Plain value types mirroring WHEELHOUSE_PLAN.md §5 (timestamps = unix seconds UTC). GRDB conformances live in the store.
public struct Repo: Codable, Sendable, Identifiable, Equatable {
    public var id: String, name: String, path: String, createdAt: Int
    public init(id: String, name: String, path: String, createdAt: Int) { self.id = id; self.name = name; self.path = path; self.createdAt = createdAt }
}
public struct Project: Codable, Sendable, Identifiable, Equatable {
    public var id: String, repoId: String, name: String
    public var branch: String?, worktreePath: String?, planPath: String?
    public var status: ProjectStatus, createdAt: Int, lastActiveAt: Int
    public init(id: String, repoId: String, name: String, branch: String? = nil, worktreePath: String? = nil, planPath: String? = nil,
                status: ProjectStatus = .live, createdAt: Int, lastActiveAt: Int) {
        self.id = id; self.repoId = repoId; self.name = name; self.branch = branch; self.worktreePath = worktreePath
        self.planPath = planPath; self.status = status; self.createdAt = createdAt; self.lastActiveAt = lastActiveAt
    }
}
public struct Session: Codable, Sendable, Identifiable, Equatable {
    public var id: String, projectId: String, agent: AgentID, title: String
    public var agentSessionId: String?, cwd: String, state: SessionState, stateReason: String?
    public var parentSessionId: String?, summary: String?, startedAt: Int, endedAt: Int?, lastEventAt: Int?
    public init(id: String, projectId: String, agent: AgentID = .claude, title: String, agentSessionId: String? = nil, cwd: String,
                state: SessionState = .idle, stateReason: String? = nil, parentSessionId: String? = nil, summary: String? = nil,
                startedAt: Int, endedAt: Int? = nil, lastEventAt: Int? = nil) {
        self.id = id; self.projectId = projectId; self.agent = agent; self.title = title; self.agentSessionId = agentSessionId
        self.cwd = cwd; self.state = state; self.stateReason = stateReason; self.parentSessionId = parentSessionId
        self.summary = summary; self.startedAt = startedAt; self.endedAt = endedAt; self.lastEventAt = lastEventAt
    }
}
public struct Todo: Codable, Sendable, Identifiable, Equatable {
    public var id: String, repoId: String?, projectId: String?, text: String, source: String?, createdAt: Int, doneAt: Int?
    public init(id: String, repoId: String? = nil, projectId: String? = nil, text: String, source: String? = nil, createdAt: Int, doneAt: Int? = nil) {
        self.id = id; self.repoId = repoId; self.projectId = projectId; self.text = text; self.source = source; self.createdAt = createdAt; self.doneAt = doneAt
    }
}
