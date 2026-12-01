import GRDB

extension WheelhouseStore {
    /// Upserts the canvas sample so `sidebarSnapshot(now:)` == `SidebarSnapshot.sample(now:)`. Idempotent.
    public func loadSampleData(now: Int) throws {
        let sample = SidebarSnapshot.sample(now: now)
        // (project id, session id, state, reason, lastEventAt) for every open session.
        let waiting: [(String, String, String, Int)] = sample.needsYou.map { ($0.projectId, $0.id, $0.reason, $0.since) }
        try db.write { db in
            for g in sample.groups {
                try g.repo.upsert(db)
                for r in g.live {
                    try r.project.upsert(db)
                    if r.state != .waiting && r.state != .idle {
                        let s = Session(id: "s-\(r.project.id.dropFirst(2))", projectId: r.project.id, title: r.project.name, cwd: r.project.worktreePath ?? "/",
                                        state: r.state, startedAt: r.project.createdAt, lastEventAt: r.project.lastActiveAt)
                        try s.upsert(db)
                    }
                }
                for i in 0..<g.archivedCount {   // bulk archived history
                    let id = "a-\(g.repo.id)-\(i)"
                    try Project(id: id, repoId: g.repo.id, name: "Archived \(i)", status: .archived, createdAt: now - 60 * 86400,
                                lastActiveAt: now - 30 * 86400 - i).upsert(db)
                }
            }
            for (pid, sid, reason, since) in waiting {
                try Session(id: sid, projectId: pid, title: "Session \(sid)", cwd: "/", state: .waiting, stateReason: reason,
                            startedAt: now - 86400, lastEventAt: since).upsert(db)
            }
            for t in sample.todos { try t.upsert(db) }
        }
    }
}

extension WheelhouseStore {
    /// Deletes exactly the rows `loadSampleData` inserts (same stable ids), nothing else. One transaction; returns rows deleted.
    /// Repos are kept if a non-sample project/todo still references them.
    @discardableResult
    public func removeSampleData() throws -> Int {
        let sample = SidebarSnapshot.sample(now: 0)
        let repoIDs = sample.groups.map(\.repo.id)
        var projectIDs = sample.groups.flatMap { $0.live.map(\.project.id) }
        for g in sample.groups { projectIDs += (0..<g.archivedCount).map { "a-\(g.repo.id)-\($0)" } }
        let liveIDs = sample.groups.flatMap { $0.live.map(\.project.id) }
        let sessionIDs = liveIDs.map { "s-\($0.dropFirst(2))" } + sample.needsYou.map(\.id)
        let todoIDs = sample.todos.map(\.id)
        func marks(_ a: [String]) -> String { a.map { _ in "?" }.joined(separator: ",") }
        return try db.write { db in
            var n = 0
            func run(_ sql: String, _ args: [String]) throws { try db.execute(sql: sql, arguments: StatementArguments(args)); n += db.changesCount }
            let sess = "SELECT id FROM sessions WHERE id IN (\(marks(sessionIDs))) AND project_id IN (\(marks(projectIDs)))"
            let sessArgs = sessionIDs + projectIDs
            try run("DELETE FROM session_events WHERE session_id IN (\(sess))", sessArgs)
            try run("DELETE FROM pending_approvals WHERE session_id IN (\(sess))", sessArgs)
            try run("DELETE FROM sessions WHERE id IN (\(marks(sessionIDs))) AND project_id IN (\(marks(projectIDs)))", sessArgs)
            try run("DELETE FROM todos WHERE id IN (\(marks(todoIDs)))", todoIDs)
            // Projects only if nothing else (a non-sample session or todo) still points at them.
            try run("""
                DELETE FROM projects WHERE id IN (\(marks(projectIDs)))
                AND NOT EXISTS (SELECT 1 FROM sessions WHERE project_id = projects.id)
                AND NOT EXISTS (SELECT 1 FROM todos WHERE project_id = projects.id)
                """, projectIDs)
            try run("""
                DELETE FROM repos WHERE id IN (\(marks(repoIDs)))
                AND NOT EXISTS (SELECT 1 FROM projects WHERE repo_id = repos.id)
                AND NOT EXISTS (SELECT 1 FROM todos WHERE repo_id = repos.id)
                """, repoIDs)
            return n
        }
    }
}
