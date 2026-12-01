import SwiftUI
import Observation

/// One repo with its live projects, as the two-level project picker shows it.
public struct ProjectPickerGroup: Identifiable, Equatable, Sendable {
    public var id: String, name: String
    public var projects: [TodoProjectChoice]
    public init(id: String, name: String, projects: [TodoProjectChoice]) { self.id = id; self.name = name; self.projects = projects }
}

/// Keyboard/selection logic of `ProjectPickerPopover` (no view code): repo level, then project level inside a repo.
@MainActor @Observable
public final class ProjectPickerModel {
    public enum Row: Equatable, Identifiable {
        case noProject
        case repo(id: String, name: String, count: Int)
        case project(id: String, name: String)
        case newProject(repoID: String?, title: String)
        public var id: String {
            switch self {
            case .noProject: "none"
            case .repo(let id, _, _): "repo:\(id)"
            case .project(let id, _): "project:\(id)"
            case .newProject(let r, _): "new:\(r ?? "")"
            }
        }
    }
    /// What a ↩ / click chose. `repo` rows never produce one (they navigate).
    public enum Pick: Equatable { case project(String?), newProject(repoID: String?) }

    public let groups: [ProjectPickerGroup]
    public let allowsNoProject: Bool
    public private(set) var repoID: String?          // nil = repo level
    public var query = "" { didSet { highlighted = 0 } }
    public var highlighted = 0

    public init(groups: [ProjectPickerGroup], allowsNoProject: Bool = true) { self.groups = groups; self.allowsNoProject = allowsNoProject }

    public var group: ProjectPickerGroup? { repoID.flatMap { id in groups.first { $0.id == id } } }
    public var inRepo: Bool { group != nil }
    private var q: String { query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    public var rows: [Row] {
        if let g = group {
            let ps = g.projects.filter { q.isEmpty || $0.name.lowercased().contains(q) }
            return ps.map { .project(id: $0.id, name: $0.name) } + [.newProject(repoID: g.id, title: "New project in \(g.name)")]
        }
        var out: [Row] = []
        if allowsNoProject && (q.isEmpty || "no project".contains(q)) { out.append(.noProject) }
        for g in groups where q.isEmpty || g.name.lowercased().contains(q) || g.projects.contains(where: { $0.name.lowercased().contains(q) }) {
            out.append(.repo(id: g.id, name: g.name, count: g.projects.count))
        }
        return out + [.newProject(repoID: nil, title: "New project…")]
    }
    public var highlightedRow: Row? { rows.indices.contains(highlighted) ? rows[highlighted] : nil }

    public func move(_ delta: Int) { highlighted = min(max(highlighted + delta, 0), max(rows.count - 1, 0)) }

    /// → : enter the highlighted repo. False when it is not a repo row.
    @discardableResult public func enterHighlighted() -> Bool {
        guard case .repo(let id, _, _)? = highlightedRow else { return false }
        repoID = id; query = ""; highlighted = 0
        return true
    }
    /// ← / esc: leave the repo, else clear the search. False when there is nothing left to undo (the caller closes).
    @discardableResult public func back() -> Bool {
        if inRepo { repoID = nil; query = ""; highlighted = 0; return true }
        if !q.isEmpty { query = ""; return true }
        return false
    }
    /// ↩ / click on a row: navigates into a repo (nil) or returns the choice.
    public func activate(_ row: Row?) -> Pick? {
        switch row {
        case .noProject: return .project(nil)
        case .project(let id, _): return .project(id)
        case .newProject(let r, _): return .newProject(repoID: r)
        case .repo: enterHighlighted(); return nil
        case nil: return nil
        }
    }
    public func activateHighlighted() -> Pick? { activate(highlightedRow) }
    /// Clicking a repo row that is not the highlighted one.
    public func click(_ i: Int) -> Pick? {
        highlighted = i
        return activateHighlighted()
    }
}
