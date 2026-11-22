import Foundation
import HelmCore

/// Frame 8 content (Bio-KYC retry flow) for snapshots and previews. Deterministic: UTC calendar, fixed `now`.
enum ProjectViewFixtures {
    static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC") ?? .gmt; return c }()
    static func ts(_ d: Int, _ h: Int, _ m: Int, month: Int = 11) -> Int {
        Int(calendar.date(from: DateComponents(year: 2026, month: month, day: d, hour: h, minute: m))?.timeIntervalSince1970 ?? 0)
    }
    static let now = ts(22, 11, 20)   // Sun Nov 22
    static let home = NSHomeDirectory()
    static let repo = Repo(id: "r-pay", name: "payments-service", path: "\(home)/code/payments-service", createdAt: ts(1, 9, 0, month: 9))
    static func project(status: ProjectStatus = .live) -> Project {
        Project(id: "p-kyc", repoId: repo.id, name: "Bio-KYC retry flow", branch: "kyc-retry-backoff",
                worktreePath: "\(home)/code/payments-service-kyc-retry", status: status, createdAt: ts(19, 9, 0), lastActiveAt: now)
    }
    private static func session(_ id: String, _ agent: AgentID, _ title: String, _ start: Int, mins: Int?, _ state: SessionState = .idle, summary: String?) -> Session {
        Session(id: id, projectId: "p-kyc", agent: agent, title: title, cwd: "\(home)/code/payments-service-kyc-retry", state: state, summary: summary,
                startedAt: start, endedAt: mins.map { start + $0 * 60 }, lastEventAt: start)
    }
    static let implement = session("s1", .claude, "Implement retry", ts(22, 10, 42), mins: nil, .waiting,
                                   summary: "Added KycRetryScheduler and the V87 migration; waiting to run handler tests")
    static let callback = session("s2", .codex, "Callback tests", ts(22, 10, 59), mins: nil, .working,
                                  summary: "Writing BioKycCallbackHandlerTest cases for 503, 429 and 422")
    static let plan = session("s3", .claude, "Plan", ts(21, 16, 10), mins: 24, summary: "Wrote PLAN.md: persisted attempts, 5-step backoff, idempotent on callback ref")
    static let survey = session("s4", .pi, "Survey existing retry code", ts(21, 14, 2), mins: 12, summary: "No retry anywhere in payments-service; Resilience4j is only used in card-service")
    static let repro = session("s5", .claude, "Repro 503 in CUB sandbox", ts(19, 11, 30), mins: 9, .error, summary: "Sandbox token expired before the repro ran; notes left in PLAN.md")

    static func days() -> [TimelineDay] {
        [TimelineDay(dayStart: ts(22, 0, 0), clusters: [[implement, callback]]),
         TimelineDay(dayStart: ts(21, 0, 0), clusters: [[plan], [survey]]),
         TimelineDay(dayStart: ts(19, 0, 0), clusters: [[repro]])]
    }
    static let todos = [
        Todo(id: "t1", repoId: repo.id, projectId: "p-kyc", text: "Backfill dead-lettered Bio-KYC callbacks", createdAt: now - 2 * 86400),
        Todo(id: "t2", repoId: repo.id, projectId: "p-kyc", text: "Alert threshold for #kyc-ops", source: "PLAN.md", createdAt: now - 86400),
    ]
    static let pullRequests: PullRequestResult = .list([
        PullRequestInfo(number: 1482, title: "Retry scheduler + attempts table", state: .draft, branch: "kyc-retry-backoff", url: "https://example.com/1482", updatedAt: now - 3600),
        PullRequestInfo(number: 1477, title: "Retryable flags in CubErrorMapper", state: .merged, branch: "cub-retryable", url: "https://example.com/1477", updatedAt: ts(20, 10, 0)),
    ])
    static let docs = [DocLink(kind: .plan, label: "PLAN.md", path: "\(home)/code/payments-service-kyc-retry/PLAN.md"),
                       DocLink(kind: .adr, label: "ADR 014", path: "\(home)/code/payments-service-kyc-retry/docs/adr/014-kyc-retry.md")]

    static func overview(status: ProjectStatus = .live) -> ProjectOverview {
        var d = days()
        if status == .archived {   // an archived project has no open sessions
            d = d.map { TimelineDay(dayStart: $0.dayStart, clusters: $0.clusters.map { $0.map { var s = $0; s.endedAt = s.endedAt ?? s.startedAt + 38 * 60; return s } }) }
        }
        return ProjectOverview(project: project(status: status), repo: repo, sessionCount: 5, lastActiveAt: now, days: d, todos: todos,
                        resumeTargetId: status == .live ? implement.id : repro.id)
    }
    static func live(health: WorktreeHealth = .ok) -> ProjectViewData {
        ProjectViewData(overview: overview(), inspection: ProjectInspection(status: WorktreeStatus(health: health, branch: "kyc-retry-backoff", ahead: 2), docs: docs),
                        pullRequests: pullRequests, now: now, calendar: calendar, runStates: ["s1": .waiting, "s2": .working], isArchived: false)
    }
    static func archived() -> ProjectViewData {
        ProjectViewData(overview: overview(status: .archived), inspection: ProjectInspection(status: WorktreeStatus(health: .ok, branch: "kyc-retry-backoff"), docs: docs),
                        pullRequests: pullRequests, now: now, calendar: calendar, runStates: [:], isArchived: true)
    }
    static func bannerWorktreeMissing() -> ProjectViewData { live(health: .worktreeMissing) }
}
