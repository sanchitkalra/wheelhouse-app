import SwiftUI
import Observation
import WheelhouseCore
import WheelhouseAgents

/// State machine of the New project sheet: repo, name, worktree. Git work goes through the service/git protocol only.
@MainActor @Observable
public final class NewProjectModel: Identifiable {
    public enum Step: Int, Sendable { case repo, name, worktree }
    public var step: Step = .repo
    public var name = "" { didSet { nameError = Self.nameProblem(name) } }
    public var knownRepos: [Repo]
    public var repo: RepoInfo?
    public private(set) var repoChoices: [RepoChoice] = []   // main checkouts only; linked worktrees fold into their repo
    public private(set) var isLoadingChoices = true
    public var repoQuery = "" { didSet { highlighted = 0 } }
    public var highlighted = 0                           // index into filteredChoices; == count is the "Choose folder…" row
    public let prefill: NewProjectPrefill?
    /// A repo is known from context (todo tag, prefilled path, selected project): `begin()` resolves it and skips the repo step.
    public let repoFromContext: Bool
    public private(set) var resolvingContext = false
    // Optional "start a session with this todo" (off by default; nothing starts without it).
    public var startWithTodo = false
    public var agent: AgentID?
    public var bypass = false
    public var availableAgents: [PickerAgent] = []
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

    init(service: ProjectService, git: any GitWorktree, picker: (any FolderPicking)?, knownRepos: [Repo], preselect: Repo?, prefill: NewProjectPrefill? = nil, repoFromContext: Bool = false) {
        self.prefill = prefill; self.repoFromContext = repoFromContext && preselect != nil; self.service = service; self.git = git; self.picker = picker; self.knownRepos = knownRepos
        repo = preselect.map { RepoInfo(path: $0.path, name: $0.name) }   // resolved to the main checkout by loadChoices()
        if let n = prefill?.name { name = n; nameError = Self.nameProblem(n) }
    }
    /// The session to start after create: only when the checkbox is ticked and an agent is chosen.
    public var startSession: (agent: AgentID, mode: LaunchMode)? {
        guard startWithTodo, let a = agent else { return nil }
        return (a, bypass && availableAgents.first { $0.id == a }?.supportsBypass == true ? .bypassPermissions : .normal)
    }
    public var firstPrompt: String? { prefill?.firstPrompt }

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
        case .repo: return repo != nil
        case .name: let n = name.trimmingCharacters(in: .whitespacesAndNewlines).count; return (1...80).contains(n)
        case .worktree: return conflicts.isEmpty && !isBusy
        }
    }

    // MARK: navigation
    /// Called when the sheet appears: with a context repo, resolve it and land on Name. If the repo no longer resolves, the repo step stays with its error.
    public func begin() async {
        guard repoFromContext, step == .repo, !resolvingContext else { return }
        resolvingContext = true; defer { resolvingContext = false }
        _ = await advance()
    }
    /// "Repository: <name> · Change" line on the Name step.
    public var showsRepoLine: Bool { repoFromContext && step == .name && repo != nil }
    public func advance() async -> Project? {
        guard !isBusy else { return nil }   // a second ↩ while a step is still working must not skip ahead or create twice
        error = nil; failure = nil
        switch step {
        case .repo:
            guard let r = repo else { return nil }
            isBusy = true; defer { isBusy = false }
            do {
                let info = try await git.inspectRepo(at: r.path)
                repo = info; repoError = nil
                branches = (try? await git.listBranches(repoPath: info.path)) ?? []
                baseBranch = info.defaultBranch
                step = .name
            } catch { repoError = error as? GitWorktreeError ?? .gitFailed(stderr: error.localizedDescription); return nil }
        case .name:
            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { nameError = "Give the project a name."; return nil }
            if nameError == nil { isBusy = true; defer { isBusy = false }; step = .worktree; await refreshPreflight() }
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
    /// Resolves the known repos to main checkouts (async git), keeps a prefilled/preselected repo selected.
    public func loadChoices() async {
        isLoadingChoices = true
        repoChoices = await service.repoChoices(known: knownRepos)
        isLoadingChoices = false
        if let r = repo { if let info = try? await git.inspectRepo(at: r.path) { select(info) } else { repo = nil } }   // a vanished preselection is dropped quietly
        highlighted = selectedIndex ?? 0
    }
    public var filteredChoices: [RepoChoice] {
        let q = repoQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return repoChoices }
        return repoChoices.filter { $0.name.lowercased().contains(q) || $0.path.lowercased().contains(q) }
    }
    public var selectedIndex: Int? { repo.flatMap { r in filteredChoices.firstIndex { $0.path == r.path } } }
    public func isSelected(_ c: RepoChoice) -> Bool { repo?.path == c.path }
    /// ↑↓: clamps; the row after the last card is "Choose folder…".
    public func moveHighlight(_ delta: Int) { highlighted = min(max(highlighted + delta, 0), filteredChoices.count) }
    /// ↩ in the repo step: a card selects it and advances; the folder row opens the picker.
    public func chooseHighlighted() async {
        let list = filteredChoices
        guard list.indices.contains(highlighted) else {
            if list.isEmpty && !repoQuery.isEmpty { return }   // typed a filter with no hits: ↩ must not open the folder picker
            await chooseFolder(); return
        }
        await choose(path: list[highlighted].path)
        if repoError == nil { _ = await advance() }
    }
    public func choose(known: Repo) async { await choose(path: known.path) }
    /// Resolves through git so a linked worktree selects its main repo's card (never a different path).
    func choose(path: String) async {
        do { select(try await git.inspectRepo(at: path)) }
        catch { repoError = error as? GitWorktreeError ?? .gitFailed(stderr: error.localizedDescription) }
    }
    public func chooseFolder() async {
        guard let url = await picker?.pickFolder(message: "Choose a Git repository") else { return }
        await choose(path: url.path)
    }
    private func select(_ info: RepoInfo) {
        repo = info; repoError = nil
        if !repoChoices.contains(where: { $0.path == info.path }) {   // a folder that is not a known repo: add a card, written only at create
            repoChoices.insert(RepoChoice(id: info.path, path: info.path, name: info.name, currentBranch: info.currentBranch, worktreeCount: info.worktreeCount), at: 0)
        }
        repoQuery = ""
        if let i = selectedIndex { highlighted = i }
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
