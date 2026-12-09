import Foundation

/// Everything the sidebar/rail/status bar need, precomputed by the store (UI never queries SQL).
public struct SidebarSnapshot: Sendable, Equatable {
    public struct ProjectRow: Sendable, Equatable, Identifiable {
        public var id: String { project.id }
        public var project: Project
        public var state: SessionState      // highest-priority state across the project's sessions
        public var needsCount: Int          // sessions in .waiting; UI shows a number only if >= 2
        public init(project: Project, state: SessionState, needsCount: Int) { self.project = project; self.state = state; self.needsCount = needsCount }
    }
    public struct RepoGroup: Sendable, Equatable, Identifiable {
        public var id: String { repo.id }
        public var repo: Repo
        public var shortLabel: String       // rail label: "pay", "onb", "mob"
        public var live: [ProjectRow]
        public var archivedCount: Int
        public var projectCount: Int { live.filter { !$0.project.isThrowaway }.count }   // excludes the throwaway
        public init(repo: Repo, shortLabel: String, live: [ProjectRow], archivedCount: Int) { self.repo = repo; self.shortLabel = shortLabel; self.live = live; self.archivedCount = archivedCount }
    }
    public struct NeedsYouItem: Sendable, Equatable, Identifiable {
        public var id: String               // session id
        public var projectId: String, projectName: String
        public var reason: String           // "Permission · ./gradlew :payments:test" / "Asked: keep the 3s ack timeout?"
        public var since: Int
        public init(id: String, projectId: String, projectName: String, reason: String, since: Int) { self.id = id; self.projectId = projectId; self.projectName = projectName; self.reason = reason; self.since = since }
    }
    public var groups: [RepoGroup]
    public var needsYou: [NeedsYouItem]     // all of them, newest first; UI shows 3 + "+N more"
    public var todos: [Todo]
    public var todoRepoNames: [String: String]   // repoId -> repo name for chips
    public var watcherCount: Int            // 0 in v1 unless seeded
    public init(groups: [RepoGroup], needsYou: [NeedsYouItem], todos: [Todo], todoRepoNames: [String: String] = [:], watcherCount: Int = 0) {
        self.groups = groups; self.needsYou = needsYou; self.todos = todos; self.todoRepoNames = todoRepoNames; self.watcherCount = watcherCount
    }
    public var openTodoCount: Int { todos.filter { $0.doneAt == nil }.count }
    public var liveCount: Int { groups.reduce(0) { $0 + $1.projectCount } }
    /// Default selection: first live row that is not a throwaway.
    public var firstSelectableProjectID: String? { groups.lazy.flatMap(\.live).first { !$0.project.isThrowaway }?.id }
}

public extension SidebarSnapshot {
    /// Canvas sample (frames 1/7). The store's "Load sample data" must produce an equal snapshot for the same `now`.
    static func sample(now: Int) -> SidebarSnapshot {
        func repo(_ id: String, _ name: String) -> Repo { Repo(id: id, name: name, path: "/code/\(name)", createdAt: now - 90 * 86400) }
        func row(_ id: String, _ repo: Repo, _ name: String, _ state: SessionState, _ needs: Int, ago: Int) -> SidebarSnapshot.ProjectRow {
            .init(project: Project(id: id, repoId: repo.id, name: name, branch: "\(id)-branch", worktreePath: "/code/wt/\(id)", createdAt: now - 5 * 86400, lastActiveAt: now - ago), state: state, needsCount: needs)
        }
        let pay = repo("r-pay", "payments-service"), onb = repo("r-onb", "onboarding-api"), mob = repo("r-mob", "mobile-app")
        let kyc = row("p-kyc", pay, "Bio-KYC retry flow", .waiting, 1, ago: 120)
        let otp = row("p-otp", pay, "Fix flaky OTP callback", .waiting, 1, ago: 360)
        let recon = row("p-recon", pay, "Settlement recon job", .working, 0, ago: 18 * 60)
        let journey = row("p-journey", onb, "Journey status API", .waiting, 2, ago: 180)
        let company = row("p-company", onb, "Company-type step skipping", .done, 0, ago: 3 * 3600)
        let sdui = row("p-sdui", mob, "SDUI homepage cards", .working, 0, ago: 41 * 60)
        let deeplink = row("p-deeplink", mob, "Card activation deeplink", .error, 0, ago: 3600)
        let pdf = row("p-pdf", mob, "Statement PDF share", .idle, 0, ago: 2 * 86400)
        let todos = [
            Todo(id: "t1", repoId: pay.id, text: "Idempotency key on CUB FD webhook", createdAt: now - 3600),
            Todo(id: "t2", repoId: pay.id, text: "Backfill dead-lettered KYC callbacks", createdAt: now - 7200),
            Todo(id: "t3", repoId: pay.id, text: "Bump IOB legal read timeout to 8s", createdAt: now - 86400),
            Todo(id: "t4", repoId: onb.id, text: "Migration for journey_steps.skipped_at", createdAt: now - 2 * 86400),
            Todo(id: "t5", repoId: mob.id, text: "Dark mode for card statement screen", createdAt: now - 3 * 86400),
        ]
        return SidebarSnapshot(
            groups: [
                .init(repo: pay, shortLabel: "pay", live: [kyc, otp, recon], archivedCount: 143),
                .init(repo: onb, shortLabel: "onb", live: [journey, company], archivedCount: 87),
                .init(repo: mob, shortLabel: "mob", live: [sdui, deeplink, pdf], archivedCount: 212),
            ],
            needsYou: [
                .init(id: "s-kyc", projectId: kyc.id, projectName: kyc.project.name, reason: "Permission · ./gradlew :payments:test", since: now),
                .init(id: "s-journey", projectId: journey.id, projectName: journey.project.name, reason: "Permission · git push origin journey-status", since: now - 180),
                .init(id: "s-otp", projectId: otp.id, projectName: otp.project.name, reason: "Asked: keep the 3s ack timeout?", since: now - 360),
                .init(id: "s-journey2", projectId: journey.id, projectName: journey.project.name, reason: "Asked: backfill old rows?", since: now - 400),
            ],
            todos: todos, todoRepoNames: [pay.id: pay.name, onb.id: onb.name, mob.id: mob.name], watcherCount: 5)
    }
}

extension SidebarSnapshot {
    /// The store never has watchers in v1; only the in-memory sample carries 5.
    package func zeroingWatchers() -> SidebarSnapshot { var s = self; s.watcherCount = 0; return s }
}
