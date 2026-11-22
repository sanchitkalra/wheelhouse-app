import Foundation

public struct RepoChoice: Equatable, Sendable, Identifiable {
    public var id: String                  // main checkout path (canonical)
    public var path: String, name: String
    public var currentBranch: String?
    public var worktreeCount: Int          // linked worktrees + the main one
    public var knownRepoId: String?        // the Repo row for this main checkout if one exists
    public init(id: String, path: String, name: String, currentBranch: String? = nil, worktreeCount: Int = 1, knownRepoId: String? = nil) {
        self.id = id; self.path = path; self.name = name; self.currentBranch = currentBranch
        self.worktreeCount = worktreeCount; self.knownRepoId = knownRepoId
    }
}

extension ProjectService {
    /// Known repos resolved to their MAIN checkout, de-duplicated; unresolvable rows are dropped.
    /// Sorted: most recently used (latest project activity) first, then name. Never throws.
    public func repoChoices(known: [Repo]) async -> [RepoChoice] {
        let git = self.git
        let infos = await withTaskGroup(of: (Int, RepoInfo?).self) { group in
            for (i, r) in known.enumerated() { group.addTask { (i, try? await git.inspectRepo(at: r.path)) } }
            var out: [Int: RepoInfo] = [:]
            for await (i, info) in group { if let info { out[i] = info } }
            return out
        }
        var byPath: [String: RepoChoice] = [:], used: [String: Int] = [:]
        let rows = (try? store.repos()) ?? known
        for (i, r) in known.enumerated() {
            guard let info = infos[i] else { continue }
            let recent = (try? store.lastActivity(repoId: r.id)) ?? r.createdAt
            used[info.path] = max(used[info.path] ?? 0, recent)
            // a row whose own path IS the main checkout wins the knownRepoId; else look the main path up
            let rowId = known.first { $0.path == info.path }?.id ?? rows.first { $0.path == info.path }?.id
            byPath[info.path] = RepoChoice(id: info.path, path: info.path, name: info.name, currentBranch: info.currentBranch,
                                           worktreeCount: info.worktreeCount, knownRepoId: rowId)
        }
        return byPath.values.sorted {
            let (a, b) = (used[$0.path] ?? 0, used[$1.path] ?? 0)
            return a != b ? a > b : ($0.name.lowercased(), $0.path) < ($1.name.lowercased(), $1.path)
        }
    }
}
