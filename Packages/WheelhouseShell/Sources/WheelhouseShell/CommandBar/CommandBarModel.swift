import Foundation
import Observation
import WheelhouseCore

/// What the bar asks the app to do. `ShellModel` executes these (ShellModel+CommandBar.swift); the model itself stays pure.
public enum CommandBarCommand: Equatable, Sendable {
    case close(restoreFocus: Bool)
    case review(NeedsYouRow)                 // select the session's project and tab, focus its terminal
    case approve(approvalID: String)         // true result only when the approval is armed and unexpired
    case openInSplit(sessionID: String)
    case selectProject(String), resumeLast(projectID: String)
    case openSession(String)
    case viewArchived(String), resumeArchived(String)
    case addTodo(text: String, projectID: String?)
    case newProject(pickRepo: Bool)
    case startSession(agent: AgentID, bypass: Bool)
    case startThrowaway(agent: AgentID, bypass: Bool)
    case archiveProject(String)
    case openArchive, setUpHooks, manageApprovalRules
}

public struct TodoTarget: Equatable, Sendable {
    public var projectID: String?, label: String
    public init(projectID: String?, label: String) { self.projectID = projectID; self.label = label }
}

/// Keyboard model and state of the bar (docs/contracts/m5.md 2.6). No AppKit, no I/O.
@MainActor @Observable
public final class CommandBarModel {
    public var context = CommandBarContext() { didSet { if context != oldValue { recompute(keep: true) } } }
    public var query = "" { didSet { if query != oldValue && todoTargets == nil { highlightedID = nil; recompute(keep: false) } } }
    public private(set) var scope: CommandBarScope = .all
    public private(set) var results = CommandBarResults()
    public private(set) var highlightedID: String? { didSet { if highlightedID != oldValue { restamp() } } }
    public private(set) var expanded: Set<CommandBarSection> = []
    /// Non-nil = todo mode (the field holds the todo text, the chip names the project).
    public private(set) var todoTargets: [TodoTarget]?
    public private(set) var todoIndex = 0
    public private(set) var focusTick = 0   // bumped on every open: the hosted view re-focuses its field
    @ObservationIgnored public var onOpenBegin: (@MainActor () -> Void)?   // DEBUG perf probe: entry of ShellModel.openCommandBar()
    @ObservationIgnored public var onBeep: (@MainActor () -> Void)?   // ⌘↩ while unarmed
    @ObservationIgnored public var onCommand: (@MainActor (CommandBarCommand) -> Bool)?

    // MARK: arming (m5 B1): ⌘↩ approves / starts bypass only after the highlighted row has been on screen for `armDelay`.
    public static let armDelay: TimeInterval = 0.35
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var shownAt = Date.distantFuture
    @ObservationIgnored private var armKey: String?
    @ObservationIgnored private var armTask: Task<Void, Never>?
    private var armTick = 0   // observed: flips the view's hint when the delay elapses

    public init(context: CommandBarContext = CommandBarContext(), clock: @escaping () -> Date = Date.init) {
        self.clock = clock; self.context = context; recompute(keep: false)
    }

    /// True once the highlighted row has been shown for `armDelay` (and a row is highlighted).
    public var isArmed: Bool { _ = armTick; return highlightedID != nil && clock() >= shownAt.addingTimeInterval(Self.armDelay) }

    /// Starts the clock when the highlighted row, or the approval behind it, changes. `force`: a fresh open.
    private func restamp(force: Bool = false) {
        var key = highlightedID
        if case .needsYou(let r)? = highlighted?.kind { key = (key ?? "") + "|" + (r.pending?.id ?? "") }
        guard force || key != armKey else { return }
        armKey = key; shownAt = clock()
        armTask?.cancel()
        armTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.armDelay + 0.02))
            guard !Task.isCancelled else { return }
            self?.armTick += 1
        }
    }

    public var isTodoMode: Bool { todoTargets != nil }
    public var todoChip: String? { todoTargets.map { $0[todoIndex].label } }
    public var placeholder: String { isTodoMode ? "What needs doing?" : (scope == .jump ? "Jump to a project" : "Jump to a project or run an action") }
    public var items: [CommandBarItem] { results.items }
    public var highlighted: CommandBarItem? { items.first { $0.id == highlightedID } }

    /// Resets to a fresh list over the current context (pure: runs the engine on a value).
    public func open() {
        query = ""; scope = .all; todoTargets = nil; expanded = []; highlightedID = nil
        focusTick += 1
        recompute(keep: false)
        restamp(force: true)
    }

    func recompute(keep: Bool) {
        guard todoTargets == nil else { return }
        results = CommandBarEngine.results(query: query, scope: scope, context: context, expanded: expanded)
        let ids = items.map(\.id)
        if !(keep && highlightedID.map(ids.contains) == true) { highlightedID = ids.first }
        restamp()   // the approval behind a kept highlight may have changed
    }

    /// The presenter calls this once the panel is key: the hosted view re-focuses its field.
    public func requestFocus() { focusTick += 1 }

    public func highlight(id: String) { if items.contains(where: { $0.id == id }) { highlightedID = id } }
    /// Mouse click: highlight, then the primary action.
    public func click(id: String) { highlight(id: id); handle(.return) }

    // MARK: keys
    /// True = the bar consumed the key (it always does for the keys it knows; inert combinations are consumed too).
    @discardableResult public func handle(_ key: CommandBarKey) -> Bool {
        if todoTargets != nil { handleTodo(key); return true }
        switch key {
        case .up: move(-1)
        case .down: move(1)
        case .text(let s): query += s
        case .escape: if !query.isEmpty { query = "" } else { send(.close(restoreFocus: true)) }
        case .tab, .backtab: break   // one mode in v1
        case .return: if let i = highlighted { activate(i, alternate: false) }
        case .commandReturn: if let i = highlighted { activate(i, alternate: true) }
        case .commandBackslash: if let i = highlighted { split(i) }
        }
        return true
    }

    private func move(_ d: Int) {
        let ids = items.map(\.id)
        guard !ids.isEmpty else { return }
        let i = highlightedID.flatMap(ids.firstIndex(of:)) ?? 0
        highlightedID = ids[min(max(i + d, 0), ids.count - 1)]
    }
    @discardableResult private func send(_ c: CommandBarCommand) -> Bool { onCommand?(c) ?? false }
    private func go(_ c: CommandBarCommand) { send(.close(restoreFocus: false)); send(c) }

    // MARK: activation (table in 2.6)
    private func activate(_ item: CommandBarItem, alternate alt: Bool) {
        guard item.enabled else { return }
        switch item.kind {
        case .more(let s, _):
            let at = items.firstIndex { $0.id == item.id } ?? 0
            expanded.insert(s); recompute(keep: false)
            highlightedID = items.indices.contains(at) ? items[at].id : items.last?.id
        case .needsYou(let row):
            if !alt { go(.review(row)) }
            else if !isArmed { onBeep?() }
            else if let p = row.pending, send(.approve(approvalID: p.id)) { send(.close(restoreFocus: true)) }
            else { onBeep?() }
        case .project(let p):
            if p.archived { go(alt ? .resumeArchived(p.id) : .viewArchived(p.id)) } else { go(alt ? .resumeLast(projectID: p.id) : .selectProject(p.id)) }
        case .session(let s): if !alt { go(.openSession(s.id)) }
        case .action(let a): action(a, item, alt)
        }
    }

    private func action(_ a: CommandBarActionID, _ item: CommandBarItem, _ alt: Bool) {
        switch a {
        case .addTodo:
            let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
            // Only the explicit "Add todo “query”" row creates from the typed text; the plain row (also matched by typing "todo") opens todo mode with the query prefilled.
            guard item.id == "action:addTodo.query", !text.isEmpty else { enterTodoMode(); return }
            if alt { send(.addTodo(text: text, projectID: context.selected?.id)); enterTodoMode(); query = "" }
            else { send(.close(restoreFocus: true)); send(.addTodo(text: text, projectID: context.selected?.id)) }
        case .jumpToProject: if !alt { scope = .jump; query = ""; expanded = []; highlightedID = nil; recompute(keep: false) }
        case .newProject: go(.newProject(pickRepo: alt))
        case .newSession:
            guard let agent = item.agent ?? context.agents?.first?.id else { return }
            if alt && !isArmed { onBeep?(); return }
            if alt && context.agents?.first(where: { $0.id == agent })?.supportsBypass != true { return }   // never silently downgrades
            go(.startSession(agent: agent, bypass: alt))
        case .newThrowawaySession:
            guard let agent = item.agent ?? context.agents?.first?.id else { return }
            if alt && !isArmed { onBeep?(); return }
            if alt && context.agents?.first(where: { $0.id == agent })?.supportsBypass != true { return }   // never silently downgrades
            go(.startThrowaway(agent: agent, bypass: alt))
        case .archiveProject: if !alt, let id = context.selected?.id { go(.archiveProject(id)) }
        case .openArchive: if !alt { go(.openArchive) }
        case .setUpHooks: if !alt { go(.setUpHooks) }
        case .manageApprovalRules: if !alt { go(.manageApprovalRules) }
        }
    }

    private func split(_ item: CommandBarItem) {
        switch item.kind {
        case .needsYou(let r): go(.openInSplit(sessionID: r.id))
        case .session(let s): go(.openInSplit(sessionID: s.id))
        default: break
        }
    }

    // MARK: todo mode
    private func enterTodoMode() {
        let sel = context.selected.flatMap { $0.isThrowaway ? nil : $0 }   // todos never link to a throwaway
        let others = context.live.filter { $0.id != sel?.id && !$0.isThrowaway }.sorted { ($0.lastActiveAt, $1.id) > ($1.lastActiveAt, $0.id) }
        var t = (sel.map { [TodoTarget(projectID: $0.id, label: "in \($0.name)")] } ?? []) + others.map { TodoTarget(projectID: $0.id, label: "in \($0.name)") }
        t.append(TodoTarget(projectID: nil, label: "No project"))
        todoTargets = t; todoIndex = sel == nil ? t.count - 1 : 0
        highlightedID = nil
    }

    private func handleTodo(_ key: CommandBarKey) {
        guard let targets = todoTargets else { return }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        switch key {
        case .text(let s): query += s
        case .tab: todoIndex = (todoIndex + 1) % targets.count
        case .backtab: todoIndex = (todoIndex + targets.count - 1) % targets.count
        case .escape: todoTargets = nil; query = ""; recompute(keep: false)
        case .return: if !text.isEmpty { send(.close(restoreFocus: true)); send(.addTodo(text: text, projectID: targets[todoIndex].projectID)) }
        case .commandReturn: if !text.isEmpty { send(.addTodo(text: text, projectID: targets[todoIndex].projectID)); query = "" }
        case .up, .down, .commandBackslash: break
        }
    }
}
