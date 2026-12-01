import Foundation

public protocol PullRequestSource: Sendable { func pullRequests(repoPath: String, branch: String) async -> PullRequestResult }

public struct PullRequestInfo: Equatable, Sendable, Identifiable {
    public enum State: String, Sendable { case open, draft, merged, closed }
    public var id: Int { number }
    public var number: Int, title: String, state: State, branch: String, url: String, updatedAt: Int
    public init(number: Int, title: String, state: State, branch: String, url: String, updatedAt: Int) {
        self.number = number; self.title = title; self.state = state; self.branch = branch; self.url = url; self.updatedAt = updatedAt
    }
}

public enum PullRequestResult: Equatable, Sendable {
    case list([PullRequestInfo])
    case unavailable(Reason)
    public enum Reason: Sendable { case ghNotInstalled, notSignedIn, noGitHubRemote, failed }
}

public struct FakePullRequestSource: PullRequestSource {
    public var result: PullRequestResult
    public init(result: PullRequestResult = .list([])) { self.result = result }
    public func pullRequests(repoPath: String, branch: String) async -> PullRequestResult { result }
}

/// Optional `gh` CLI; any problem degrades to `.unavailable`.
public struct GhPullRequestSource: PullRequestSource {
    public var searchPaths: [String]
    public init(searchPaths: [String] = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]) { self.searchPaths = searchPaths }

    public func pullRequests(repoPath: String, branch: String) async -> PullRequestResult {
        guard let gh = searchPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return .unavailable(.ghNotInstalled) }
        let r = await ProcessRunner.run(gh, ["pr", "list", "--head", branch, "--state", "all", "--limit", "10",
                                            "--json", "number,title,isDraft,state,headRefName,url,updatedAt"],
                                        cwd: repoPath, env: ["GH_PROMPT_DISABLED": "1", "NO_COLOR": "1"], timeout: 5)
        if r.status == 0 { return Self.parse(r.stdout) }
        let err = r.stderr.lowercased()
        if err.contains("auth login") || err.contains("not logged") { return .unavailable(.notSignedIn) }
        if err.contains("no github remote") || err.contains("none of the git remotes") || err.contains("not a github") { return .unavailable(.noGitHubRemote) }
        return .unavailable(.failed)
    }

    public static func parse(_ json: String) -> PullRequestResult {
        struct Raw: Decodable { var number: Int; var title: String; var isDraft: Bool?; var state: String; var headRefName: String; var url: String; var updatedAt: String? }
        guard let raw = try? JSONDecoder().decode([Raw].self, from: Data(json.utf8)) else { return .unavailable(.failed) }
        let iso = ISO8601DateFormatter()
        return .list(raw.map { r in
            let state: PullRequestInfo.State = switch r.state.uppercased() {
            case "MERGED": .merged
            case "CLOSED": .closed
            default: r.isDraft == true ? .draft : .open
            }
            let ts = r.updatedAt.flatMap { iso.date(from: $0) }.map { Int($0.timeIntervalSince1970) } ?? 0
            return PullRequestInfo(number: r.number, title: r.title, state: state, branch: r.headRefName, url: r.url, updatedAt: ts)
        })
    }
}
