import Foundation
import WheelhouseCore

public struct IndexedProject: Equatable, Sendable, Identifiable {
    public var id: String, name: String, repoName: String, repoPath: String
    public var state: SessionState, needsCount: Int, lastActiveAt: Int
    public var archived: Bool, sessionCount: Int
    public var isThrowaway = false   // set from Throwaway.isThrowaway
    public init(id: String, name: String, repoName: String, repoPath: String = "", state: SessionState = .idle, needsCount: Int = 0,
                lastActiveAt: Int = 0, archived: Bool = false, sessionCount: Int = 0) {
        self.id = id; self.name = name; self.repoName = repoName; self.repoPath = repoPath; self.state = state; self.needsCount = needsCount
        self.lastActiveAt = lastActiveAt; self.archived = archived; self.sessionCount = sessionCount
    }
}

/// Sessions of LIVE projects only (open + the 20 newest closed per project).
public struct IndexedSession: Equatable, Sendable, Identifiable {
    public var id: String, projectId: String, projectName: String, title: String, agent: AgentID
    public var state: SessionState, open: Bool, lastEventAt: Int
    public init(id: String, projectId: String, projectName: String, title: String, agent: AgentID = .claude,
                state: SessionState = .idle, open: Bool = false, lastEventAt: Int = 0) {
        self.id = id; self.projectId = projectId; self.projectName = projectName; self.title = title; self.agent = agent
        self.state = state; self.open = open; self.lastEventAt = lastEventAt
    }
}

public struct CommandBarContext: Equatable, Sendable {
    public var needsYou: [NeedsYouRow]
    public var live: [IndexedProject], archived: [IndexedProject], sessions: [IndexedSession]
    public var selected: IndexedProject?        // nil when none or when an archived project is being viewed
    public var agents: [PickerAgent]?           // nil = still detecting
    public var sessionBlock: String?            // non-nil = starting sessions is blocked, the reason
    public var now: Int
    public var canCreateProject: Bool           // projectService != nil
    public init(needsYou: [NeedsYouRow] = [], live: [IndexedProject] = [], archived: [IndexedProject] = [], sessions: [IndexedSession] = [],
                selected: IndexedProject? = nil, agents: [PickerAgent]? = nil, sessionBlock: String? = nil, now: Int = 0, canCreateProject: Bool = true) {
        self.needsYou = needsYou; self.live = live; self.archived = archived; self.sessions = sessions; self.selected = selected
        self.agents = agents; self.sessionBlock = sessionBlock; self.now = now; self.canCreateProject = canCreateProject
    }
}

public enum CommandBarActionID: String, CaseIterable, Sendable {
    case addTodo, jumpToProject, newProject, newSession, newThrowawaySession, archiveProject, openArchive, setUpHooks, manageApprovalRules
    // createWatcher is post-v1: no case, so it cannot be shown by accident
}

public enum CommandBarSection: String, Sendable { case needsYou, actions, recent, jump }

public struct KeyHintSpec: Equatable, Sendable {
    public var keys: String, label: String
    public init(_ keys: String, _ label: String) { self.keys = keys; self.label = label }
}

public struct CommandBarItem: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case needsYou(NeedsYouRow), action(CommandBarActionID), project(IndexedProject), session(IndexedSession), more(CommandBarSection, hidden: Int)
    }
    public var id: String           // "needs:<sessionId>" "action:<id>" "project:<id>" "session:<id>" "more:<section>"
    public var kind: Kind
    public var title: String
    public var subtitle: String?
    public var trailing: String?    // relative age or counts
    public var badge: String?       // "Archived", "allowlisted"
    public var hints: [KeyHintSpec]
    public var enabled: Bool
    public var disabledReason: String?
    public var agent: AgentID?      // per-agent "New session in <project> · Codex" rows
    public init(id: String, kind: Kind, title: String, subtitle: String? = nil, trailing: String? = nil, badge: String? = nil,
                hints: [KeyHintSpec] = [], enabled: Bool = true, disabledReason: String? = nil, agent: AgentID? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.subtitle = subtitle; self.trailing = trailing; self.badge = badge
        self.hints = hints; self.enabled = enabled; self.disabledReason = disabledReason; self.agent = agent
    }
}

public enum CommandBarScope: Equatable, Sendable { case all, jump }

public struct CommandBarResults: Equatable, Sendable {
    public var sections: [(CommandBarSection, [CommandBarItem])]
    public init(sections: [(CommandBarSection, [CommandBarItem])] = []) { self.sections = sections }
    public var isEmpty: Bool { sections.allSatisfy { $0.1.isEmpty } }
    public var items: [CommandBarItem] { sections.flatMap { $0.1 } }
    public static func == (a: Self, b: Self) -> Bool {
        a.sections.count == b.sections.count && zip(a.sections, b.sections).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
    }
}

public enum CommandBarKey: Equatable, Sendable { case up, down, `return`, commandReturn, commandBackslash, escape, tab, backtab, text(String) }
