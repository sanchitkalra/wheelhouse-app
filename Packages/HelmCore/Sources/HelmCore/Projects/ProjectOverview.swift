import Foundation
import GRDB

public struct TimelineDay: Sendable, Equatable, Identifiable {
    public var id: Int { dayStart }
    public var dayStart: Int
    public var clusters: [[Session]]      // newest cluster first; sessions inside by startedAt asc
    public init(dayStart: Int, clusters: [[Session]]) { self.dayStart = dayStart; self.clusters = clusters }
}

public struct ProjectOverview: Sendable, Equatable {
    public var project: Project, repo: Repo
    public var sessionCount: Int
    public var lastActiveAt: Int
    public var days: [TimelineDay]
    public var todos: [Todo]
    public var resumeTargetId: String?
    public init(project: Project, repo: Repo, sessionCount: Int, lastActiveAt: Int, days: [TimelineDay], todos: [Todo], resumeTargetId: String?) {
        self.project = project; self.repo = repo; self.sessionCount = sessionCount; self.lastActiveAt = lastActiveAt
        self.days = days; self.todos = todos; self.resumeTargetId = resumeTargetId
    }
}

extension HelmStore {
    /// DB only, cheap; live or archived.
    public func projectOverview(id: String, now: Int, calendar: Calendar) throws -> ProjectOverview? {
        try db.read { db in
            guard let project = try Project.fetchOne(db, key: id), let repo = try Repo.fetchOne(db, key: project.repoId) else { return nil }
            let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sessions WHERE project_id = ? AND parent_session_id IS NULL", arguments: [id]) ?? 0
            let newest = try Session.fetchAll(db, sql: """
                SELECT * FROM sessions WHERE project_id = ? AND parent_session_id IS NULL ORDER BY started_at DESC, id DESC LIMIT 200
                """, arguments: [id])
            let open = try Session.fetchAll(db, sql: "SELECT * FROM sessions WHERE project_id = ? AND parent_session_id IS NULL AND ended_at IS NULL", arguments: [id])
            var target = open.max { (($0.lastEventAt ?? $0.startedAt), $0.id) < (($1.lastEventAt ?? $1.startedAt), $1.id) }?.id
            if target == nil {
                target = try Session.fetchOne(db, sql: """
                    SELECT * FROM sessions WHERE project_id = ? AND parent_session_id IS NULL AND ended_at IS NOT NULL
                    ORDER BY ended_at DESC, id DESC LIMIT 1
                    """, arguments: [id])?.id
            }
            return ProjectOverview(project: project, repo: repo, sessionCount: count, lastActiveAt: project.lastActiveAt,
                                   days: Self.timeline(newest, now: now, calendar: calendar),
                                   todos: try Self.todos(db, projectId: id), resumeTargetId: target)
        }
    }

    /// Overlapping sessions form a cluster; a cluster sits on the local day of its first start.
    static func timeline(_ sessions: [Session], now: Int, calendar: Calendar) -> [TimelineDay] {
        var clusters: [[Session]] = []
        var clusterEnd = Int.min
        for s in sessions.sorted(by: { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }) {
            let end = max(s.endedAt ?? now, s.startedAt)
            if !clusters.isEmpty, s.startedAt < clusterEnd {
                clusters[clusters.count - 1].append(s); clusterEnd = max(clusterEnd, end)
            } else {
                clusters.append([s]); clusterEnd = end
            }
        }
        var byDay: [Int: [[Session]]] = [:]
        for c in clusters {
            let day = Int(calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(c[0].startedAt))).timeIntervalSince1970)
            byDay[day, default: []].append(c)
        }
        return byDay.keys.sorted(by: >).map { TimelineDay(dayStart: $0, clusters: byDay[$0, default: []].reversed()) }
    }
}
