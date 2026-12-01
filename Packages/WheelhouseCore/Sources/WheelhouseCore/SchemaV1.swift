// Embedded verbatim from docs/contracts/schema-v1.sql (user-approved). Do not edit; add v2 migrations instead.
enum SchemaV1 {
    static let sql = #"""
-- Wheelhouse schema v1 (approved by the user, M2). Forward-only migrations; unix seconds UTC.
CREATE TABLE repos (
  id TEXT PRIMARY KEY, name TEXT NOT NULL, path TEXT NOT NULL UNIQUE, created_at INTEGER NOT NULL);

CREATE TABLE projects (
  id TEXT PRIMARY KEY, repo_id TEXT NOT NULL REFERENCES repos(id),
  name TEXT NOT NULL, branch TEXT, worktree_path TEXT,
  status TEXT NOT NULL CHECK (status IN ('live','archived')) DEFAULT 'live',
  plan_path TEXT, created_at INTEGER NOT NULL, last_active_at INTEGER NOT NULL);
CREATE INDEX idx_projects_repo ON projects(repo_id, status);

CREATE TABLE sessions (
  id TEXT PRIMARY KEY, project_id TEXT NOT NULL REFERENCES projects(id),
  agent TEXT NOT NULL CHECK (agent IN ('claude','codex','pi','other')),
  title TEXT NOT NULL, agent_session_id TEXT, cwd TEXT NOT NULL,
  state TEXT NOT NULL CHECK (state IN ('working','waiting','done','idle','error')) DEFAULT 'idle',
  state_reason TEXT, parent_session_id TEXT REFERENCES sessions(id),
  summary TEXT, started_at INTEGER NOT NULL, ended_at INTEGER, last_event_at INTEGER);
CREATE INDEX idx_sessions_project ON sessions(project_id, started_at);
CREATE INDEX idx_sessions_parent ON sessions(parent_session_id);
CREATE UNIQUE INDEX idx_sessions_agent_id ON sessions(agent, agent_session_id) WHERE agent_session_id IS NOT NULL;

CREATE TABLE session_events (
  id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL REFERENCES sessions(id),
  ts INTEGER NOT NULL, kind TEXT NOT NULL, payload_json TEXT);
CREATE INDEX idx_events_session ON session_events(session_id, ts);

CREATE TABLE todos (
  id TEXT PRIMARY KEY, repo_id TEXT REFERENCES repos(id), project_id TEXT REFERENCES projects(id),
  text TEXT NOT NULL, source TEXT, created_at INTEGER NOT NULL, done_at INTEGER);
CREATE INDEX idx_todos_repo ON todos(repo_id);
CREATE INDEX idx_todos_project ON todos(project_id);

CREATE TABLE approval_rules (
  id TEXT PRIMARY KEY, tool TEXT NOT NULL,
  pattern_kind TEXT NOT NULL CHECK (pattern_kind IN ('exact','glob')), pattern TEXT NOT NULL,
  created_at INTEGER NOT NULL);
CREATE UNIQUE INDEX idx_rules_unique ON approval_rules(tool, pattern_kind, pattern);

CREATE TABLE pending_approvals (
  id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions(id),
  tool TEXT NOT NULL, command TEXT, cwd TEXT, created_at INTEGER NOT NULL,
  resolved_at INTEGER, decision TEXT CHECK (decision IN ('allow','deny','fallthrough')));
CREATE INDEX idx_approvals_session ON pending_approvals(session_id, resolved_at);
"""#
}
