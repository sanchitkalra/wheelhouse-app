import GRDB

enum SampleData {
    static let marker = "s-kyc"
    static let watchers = 5
}

extension HelmStore {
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
