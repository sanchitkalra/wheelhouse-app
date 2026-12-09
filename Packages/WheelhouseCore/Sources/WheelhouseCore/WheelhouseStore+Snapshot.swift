import GRDB

extension WheelhouseStore {
    static func snapshot(_ db: Database, now: Int) throws -> SidebarSnapshot {
        let repos = try Repo.fetchAll(db)
        let repoById = Dictionary(uniqueKeysWithValues: repos.map { ($0.id, $0) })
        let live = try Project.filter(Column("status") == ProjectStatus.live.rawValue)
            .order(Column("last_active_at").desc).fetchAll(db)
        let open = try Session.filter(Column("ended_at") == nil).fetchAll(db)
        let sessionsByProject = Dictionary(grouping: open, by: \.projectId)
        let projectById = Dictionary(uniqueKeysWithValues: live.map { ($0.id, $0) })

        var archived: [String: Int] = [:]
        for r in try Row.fetchAll(db, sql: "SELECT repo_id, COUNT(*) AS n FROM projects WHERE status = 'archived' GROUP BY repo_id") {
            archived[r["repo_id"]] = r["n"]
        }

        let rows = Dictionary(grouping: live, by: \.repoId)
        let groups: [SidebarSnapshot.RepoGroup] = repos.compactMap { repo in
            let projects = rows[repo.id] ?? []
            let archivedCount = archived[repo.id] ?? 0
            guard !projects.isEmpty || archivedCount > 0 else { return nil }   // archived-only repos keep a group (Archive row)
            let live = (projects.filter(\.isThrowaway) + projects.filter { !$0.isThrowaway }).map { p -> SidebarSnapshot.ProjectRow in
                let ss = sessionsByProject[p.id] ?? []
                return .init(project: p, state: SessionState.summary(ss.map(\.state)), needsCount: ss.filter { $0.state == .waiting }.count)
            }
            return .init(repo: repo, shortLabel: String(repo.name.prefix(3)), live: live, archivedCount: archivedCount)
        }.sorted {
            switch ($0.live.first { !$0.project.isThrowaway }, $1.live.first { !$0.project.isThrowaway }) {
            case let (a?, b?) where a.project.lastActiveAt != b.project.lastActiveAt: return a.project.lastActiveAt > b.project.lastActiveAt
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.repo.name < $1.repo.name
            }
        }

        let needs: [SidebarSnapshot.NeedsYouItem] = open.filter { $0.state == .waiting }.compactMap { s in
            guard let p = projectById[s.projectId] else { return nil }
            return .init(id: s.id, projectId: p.id, projectName: p.isThrowaway ? "\(Throwaway.displayName) · \(repoById[p.repoId]?.name ?? "")" : p.name, reason: s.stateReason ?? "", since: s.lastEventAt ?? s.startedAt)
        }.sorted { $0.since > $1.since }

        let open_ = try Todo.filter(Column("done_at") == nil).order(Column("created_at").desc, Column("id")).fetchAll(db)
        let recentDone = try Todo.filter(Column("done_at") != nil && Column("done_at") >= now - 86400)
            .order(Column("done_at").desc, Column("id")).fetchAll(db)
        let todos = open_ + recentDone
        return SidebarSnapshot(groups: groups, needsYou: needs, todos: todos,
                               todoRepoNames: repoById.mapValues(\.name).filter { id, _ in todos.contains { $0.repoId == id } },
                               watcherCount: 0)
    }
}
