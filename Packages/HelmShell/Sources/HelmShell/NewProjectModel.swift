import SwiftUI
import Observation
import HelmCore

/// State machine of the New project sheet: name, repo, worktree. Git work goes through the service/git protocol only.
@MainActor @Observable
public final class NewProjectModel: Identifiable {
    public enum Step: Int, Sendable { case name, repo, worktree }
    public var step: Step = .name
    public var name = "" { didSet { nameError = Self.nameProblem(name) } }
    public var knownRepos: [Repo]
    public var repo: RepoInfo?
    public private(set) var picked: RepoInfo?           // a folder chosen this session that is not a known repo yet
    public var branches: [String] = []
    public var baseBranch: String?
    public private(set) var conflicts: [GitWorktreeError] = []
    public private(set) var error: GitWorktreeError?
    public private(set) var failure: String?
    public private(set) var isBusy = false
    public private(set) var nameError: String?
    public private(set) var repoError: GitWorktreeError?
    private var branchOverride: String?
    private var pathOverride: String?
    @ObservationIgnored private let service: ProjectService
    @ObservationIgnored private let git: any GitWorktree
    @ObservationIgnored private let picker: (any FolderPicking)?

    init(service: ProjectService, git: any GitWorktree, picker: (any FolderPicking)?, knownRepos: [Repo], preselect: Repo?) {
        self.service = service; self.git = git; self.picker = picker; self.knownRepos = knownRepos
        repo = preselect.map { RepoInfo(path: $0.path, name: $0.name) }   // refined by inspectRepo when leaving the repo step
    }

    // MARK: derived defaults (used until the user edits the field)
    public var derivedBranch: String { WorktreeNaming.branch(forName: name) }
    public var derivedPath: String { WorktreeNaming.worktreePath(repoPath: repo?.path ?? "", slug: WorktreeNaming.slug(name)) }
    public var branch: String { get { branchOverride ?? derivedBranch } set { branchOverride = newValue } }
    public var worktreePath: String { get { pathOverride ?? derivedPath } set { pathOverride = newValue } }

    static func nameProblem(_ s: String) -> String? {
        s.trimmingCharacters(in: .whitespacesAndNewlines).count > 80 ? "Keep the name under 80 characters." : nil
    }
    public var canAdvance: Bool {
        switch step {
        case .name: let n = name.trimmingCharacters(in: .whitespacesAndNewlines).count; return (1...80).contains(n)
        case .repo: return repo != nil
        case .worktree: return conflicts.isEmpty && !isBusy
        }
    }

    // MARK: navigation
    public func advance() async -> Project? {
        error = nil; failure = nil
        switch step {
        case .name:
            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { nameError = "Give the project a name."; return nil }
            if nameError == nil { step = .repo }
        case .repo:
            guard let r = repo else { return nil }
            isBusy = true; defer { isBusy = false }
            do {
                let info = try await git.inspectRepo(at: r.path)
                repo = info; repoError = nil
                branches = (try? await git.listBranches(repoPath: info.path)) ?? []
                baseBranch = info.defaultBranch
                step = .worktree
            } catch { repoError = error as? GitWorktreeError ?? .gitFailed(stderr: error.localizedDescription); return nil }
            await refreshPreflight()
        case .worktree:
            guard canAdvance else { return nil }
            return await create()
        }
        return nil
    }
    public func back() {
        error = nil; failure = nil
        if let s = Step(rawValue: step.rawValue - 1) { step = s }
    }

    private func create() async -> Project? {
        guard let r = repo else { return nil }
        isBusy = true; defer { isBusy = false }
        do {
            return try await service.createProject(NewProjectRequest(name: name, repoPath: r.path, branch: branch, worktreePath: worktreePath, baseBranch: baseBranch))
        } catch let e as GitWorktreeError {
            error = e
            conflicts = await git.preflight(request(r))   // a race (branch taken meanwhile) shows as a normal conflict
        } catch StoreError.emptyName { step = .name; nameError = "Give the project a name." }
        catch { failure = ShellModel.message(error) }
        return nil
    }

    // MARK: repo step
    public func choose(known: Repo) async { await choose(path: known.path) }
    func choose(path: String) async {
        do { repo = try await git.inspectRepo(at: path); repoError = nil }
        catch { repoError = error as? GitWorktreeError ?? .gitFailed(stderr: error.localizedDescription) }
    }
    public func chooseFolder() async {
        guard let url = await picker?.pickFolder(message: "Choose a Git repository") else { return }
        do {
            let info = try await git.inspectRepo(at: url.path)
            repoError = nil; repo = info
            if !knownRepos.contains(where: { $0.path == info.path }) { picked = info }   // known: the existing row is selected
        } catch { repoError = error as? GitWorktreeError ?? .gitFailed(stderr: error.localizedDescription) }
    }
    /// Radio-list rows: known repos, then a freshly picked one.
    public var repoChoices: [RepoInfo] {
        knownRepos.map { RepoInfo(path: $0.path, name: $0.name) } + (picked.map { [$0] } ?? [])
    }

    // MARK: worktree step
    func request(_ r: RepoInfo) -> WorktreeRequest { WorktreeRequest(repoPath: r.path, branch: branch, worktreePath: worktreePath, baseBranch: baseBranch) }
    public func refreshPreflight() async {
        guard let r = repo else { return }
        conflicts = await git.preflight(request(r))
    }
    public func chooseWorktreeFolder() async {
        guard let url = await picker?.pickFolder(message: "Choose where to create the worktree") else { return }
        worktreePath = url.appendingPathComponent(URL(fileURLWithPath: worktreePath).lastPathComponent).path
        await refreshPreflight()
    }
    /// "Use <suggestion>" on a branchExists / pathExists conflict.
    public func applySuggestion(for e: GitWorktreeError) {
        guard let s = e.suggestion else { return }
        switch e { case .branchExists: branch = s; case .pathExists: worktreePath = s; default: return }
        Task { await refreshPreflight() }
    }
}
