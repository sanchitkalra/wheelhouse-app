import GRDB

extension HelmStore {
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
        let groups: [SidebarSnapshot.RepoGroup] = rows.compactMap { repoId, projects in
            guard let repo = repoById[repoId] else { return nil }
            let live = projects.map { p -> SidebarSnapshot.ProjectRow in
                let ss = sessionsByProject[p.id] ?? []
                return .init(project: p, state: SessionState.summary(ss.map(\.state)), needsCount: ss.filter { $0.state == .waiting }.count)
            }
            return .init(repo: repo, shortLabel: String(repo.name.prefix(3)), live: live, archivedCount: archived[repoId] ?? 0)
        }.sorted { ($0.live.first?.project.lastActiveAt ?? 0) > ($1.live.first?.project.lastActiveAt ?? 0) }

        let needs: [SidebarSnapshot.NeedsYouItem] = open.filter { $0.state == .waiting }.compactMap { s in
            guard let p = projectById[s.projectId] else { return nil }
            return .init(id: s.id, projectId: p.id, projectName: p.name, reason: s.stateReason ?? "", since: s.lastEventAt ?? s.startedAt)
        }.sorted { $0.since > $1.since }

        let todos = try Todo.filter(Column("done_at") == nil).order(Column("created_at").desc).fetchAll(db)
        let sample = try Session.fetchOne(db, key: SampleData.marker) != nil  // ponytail: sample marker stands in for a watcher registry
        return SidebarSnapshot(groups: groups, needsYou: needs, todos: todos,
                               todoRepoNames: repoById.mapValues(\.name).filter { id, _ in todos.contains { $0.repoId == id } },
                               watcherCount: sample ? SampleData.watchers : 0)
    }
}
