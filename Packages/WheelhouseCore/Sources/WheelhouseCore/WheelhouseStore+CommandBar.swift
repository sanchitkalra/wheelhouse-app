import GRDB

/// A closed session as the command bar indexes it (live projects only; sessions of archived projects are never searchable).
public struct SessionIndexRow: Equatable, Sendable, Identifiable {
    public var id: String, projectId: String, projectName: String, title: String
    public var agent: AgentID, state: SessionState, lastEventAt: Int
    public init(id: String, projectId: String, projectName: String, title: String, agent: AgentID, state: SessionState, lastEventAt: Int) {
        self.id = id; self.projectId = projectId; self.projectName = projectName; self.title = title
        self.agent = agent; self.state = state; self.lastEventAt = lastEventAt
    }
}

extension WheelhouseStore {
    /// The `limitPerProject` newest CLOSED top-level sessions of each live project (open ones come from the session manager, in memory).
    /// Read off the open path: the bar keeps this as a cache.
    public func indexSessions(limitPerProject: Int) throws -> [SessionIndexRow] {
        try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, project_id, project_name, title, agent, state, ts FROM (
                  SELECT s.id, s.project_id, p.name AS project_name, s.title, s.agent, s.state,
                         COALESCE(s.last_event_at, s.ended_at, s.started_at) AS ts,
                         ROW_NUMBER() OVER (PARTITION BY s.project_id ORDER BY s.ended_at DESC, s.id DESC) AS rn
                  FROM sessions s JOIN projects p ON p.id = s.project_id
                  WHERE p.status = 'live' AND s.ended_at IS NOT NULL AND s.parent_session_id IS NULL)
                WHERE rn <= ? ORDER BY ts DESC, id
                """, arguments: [limitPerProject]).map {
                SessionIndexRow(id: $0["id"], projectId: $0["project_id"], projectName: $0["project_name"], title: $0["title"],
                                agent: AgentID(rawValue: $0["agent"]) ?? .other, state: SessionState(rawValue: $0["state"]) ?? .idle, lastEventAt: $0["ts"])
            }
        }
    }
}
