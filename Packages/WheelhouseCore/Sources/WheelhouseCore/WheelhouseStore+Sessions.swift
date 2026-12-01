import GRDB

// Session lifecycle helpers (docs/contracts/m3.md). Events never carry command output or file contents.
extension WheelhouseStore {
    public func session(id: String) throws -> Session? { try db.read { try Session.fetchOne($0, key: id) } }
    public func project(id: String) throws -> Project? { try db.read { try Project.fetchOne($0, key: id) } }
    public func repo(id: String) throws -> Repo? { try db.read { try Repo.fetchOne($0, key: id) } }

    public func openSessions(projectId: String) throws -> [Session] {
        try db.read {
            try Session.fetchAll($0, sql: "SELECT * FROM sessions WHERE project_id = ? AND ended_at IS NULL ORDER BY started_at, id",
                                 arguments: [projectId])
        }
    }
    /// Most recently closed session of the project (⇧⌘T).
    public func lastClosedSession(projectId: String) throws -> Session? {
        try db.read {
            try Session.fetchOne($0, sql: "SELECT * FROM sessions WHERE project_id = ? AND ended_at IS NOT NULL ORDER BY ended_at DESC, id DESC LIMIT 1",
                                 arguments: [projectId])
        }
    }
    public func setAgentSessionId(id: String, _ agentSessionId: String) throws {
        try exec("UPDATE sessions SET agent_session_id = ? WHERE id = ?", [agentSessionId, id])
    }
    public func setSessionTitle(id: String, _ title: String) throws {
        try exec("UPDATE sessions SET title = ? WHERE id = ?", [title, id])
    }
    /// `state` should be .idle or .error.
    public func endSession(id: String, state: SessionState, at: Int) throws {
        try exec("UPDATE sessions SET ended_at = ?, state = CASE WHEN ? = 'idle' AND state = 'done' THEN 'done' ELSE ? END, state_reason = NULL WHERE id = ?", [at, state.rawValue, state.rawValue, id])   // finished work stays finished
    }
    public func reopenSession(id: String, at: Int) throws {
        try exec("UPDATE sessions SET ended_at = NULL, state = 'idle', state_reason = NULL, last_event_at = ? WHERE id = ?", [at, id])
    }
    /// App launch: no agent is running yet, so every open session is idle.
    public func markAllOpenSessionsDetached(at: Int) throws {
        try exec("UPDATE sessions SET state = 'idle', state_reason = NULL WHERE ended_at IS NULL AND state != 'done'", [])   // done stays done
    }
    public func recordEvent(sessionId: String, kind: String, payloadJSON: String?, at: Int) throws {
        try exec("INSERT INTO session_events (session_id, ts, kind, payload_json) VALUES (?, ?, ?, ?)",
                 [sessionId, at, kind, payloadJSON])
    }
    private func exec(_ sql: String, _ args: StatementArguments) throws {
        try db.write { try $0.execute(sql: sql, arguments: args) }
    }
}
