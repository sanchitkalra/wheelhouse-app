import Foundation
import WheelhouseCore

/// Action rows and their availability (docs/contracts/m5.md section 6).
extension CommandBarEngine {
    static let keywords: [CommandBarActionID: String] = [
        .addTodo: "todo task capture", .jumpToProject: "go switch open", .newProject: "create repo worktree",
        .newSession: "agent claude codex pi start", .archiveProject: "archive", .openArchive: "archived history",
        .setUpHooks: "hooks install verify", .manageApprovalRules: "allowlist approve permissions",
        .newThrowawaySession: "throwaway scratch quick temp",
    ]

    /// Candidates in canonical order. An empty query lists only the four everyday actions; the rest appear when typed.
    static func actionCands(_ q: String, _ c: CommandBarContext) -> [Cand] {
        let typed = !q.isEmpty
        var out: [Cand] = []
        for id in CommandBarActionID.allCases {
            func cand(_ item: CommandBarItem) -> Cand { Cand(item: item, keywords: keywords[id]) }
            func item(_ title: String, subtitle: String? = nil, trailing: String? = nil, hints: [KeyHintSpec] = [KeyHintSpec("↩", "run")],
                      enabled: Bool = true, reason: String? = nil) -> CommandBarItem {
                CommandBarItem(id: "action:\(id.rawValue)", kind: .action(id), title: title, subtitle: subtitle, trailing: trailing,
                               hints: enabled ? hints : [], enabled: enabled, disabledReason: enabled ? nil : reason)
            }
            switch id {
            case .addTodo: out.append(cand(item("Add todo", hints: [KeyHintSpec("↩", "write")])))
            case .jumpToProject:
                guard !c.live.isEmpty else { continue }
                out.append(cand(item("Jump to project", trailing: "\(c.live.filter { !$0.isThrowaway }.count) live · \(c.archived.count) archived", hints: [KeyHintSpec("↩", "choose")])))
            case .newProject:
                out.append(cand(item("New project", subtitle: c.selected.map { "in \($0.repoName)" }, hints: [KeyHintSpec("↩", "new"), KeyHintSpec("⌘↩", "pick repo")],
                                     enabled: c.canCreateProject, reason: "Not available")))
            case .newSession:
                guard let sel = c.selected else { continue }
                out += newSessionCands(q, c, sel)
            case .newThrowawaySession:
                guard typed, let sel = c.selected else { continue }   // typed only: the empty list keeps the four everyday actions
                out += newSessionCands(q, c, sel, throwaway: true)
            case .archiveProject:
                guard typed, let sel = c.selected, !sel.isThrowaway else { continue }
                out.append(cand(item("Archive \(sel.name)", hints: [KeyHintSpec("↩", "archive")])))
            case .openArchive:
                guard typed, !c.archived.isEmpty else { continue }
                out.append(cand(item("Open archive", trailing: "\(c.archived.count) archived", hints: [KeyHintSpec("↩", "open")])))
            case .setUpHooks: if typed { out.append(cand(item("Set up hooks", hints: [KeyHintSpec("↩", "open")]))) }
            case .manageApprovalRules: if typed { out.append(cand(item("Manage approval rules", hints: [KeyHintSpec("↩", "open")]))) }
            }
        }
        return out
    }

    /// One row with the default agent; when the query names an installed agent, that agent's row(s) instead.
    private static func newSessionCands(_ q: String, _ c: CommandBarContext, _ sel: IndexedProject, throwaway: Bool = false) -> [Cand] {
        // a throwaway runs in the repo checkout, so the selected project's sessionBlock does not apply
        let reason: String? = (throwaway ? nil : c.sessionBlock) ?? (c.agents == nil ? "Looking for installed agents…" : (c.agents?.isEmpty == true ? "No agents found" : nil))
        let agents = c.agents ?? []
        let tokens = q.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let named = agents.filter { a in tokens.contains { t in t.count >= 2 && ([a.id.rawValue] + a.name.lowercased().split(separator: " ").map(String.init)).contains { $0.hasPrefix(t) } } }
        func row(_ a: PickerAgent?, named: Bool) -> Cand {
            var hints = [KeyHintSpec("↩", "start")]
            if a?.supportsBypass == true { hints.append(KeyHintSpec("⌘↩", "bypass permissions")) }
            let key = throwaway ? "newThrowawaySession" : "newSession", kind: CommandBarActionID = throwaway ? .newThrowawaySession : .newSession
            let base = throwaway ? "New throwaway session in \(sel.repoName)" : "New session in \(sel.name)"
            let item = CommandBarItem(
                id: named ? "action:\(key).\(a?.id.rawValue ?? "")" : "action:\(key)", kind: .action(kind),
                title: named ? base + " · " + (a?.name ?? "") : base,
                trailing: named ? nil : agents.filter { $0.id != .other }.map(\.name).joined(separator: " · "),
                hints: reason == nil ? hints : [], enabled: reason == nil, disabledReason: reason, agent: (a ?? agents.first)?.id)
            return Cand(item: item, keywords: keywords[kind])
        }
        return named.isEmpty ? [row(nil, named: false)] : named.map { row($0, named: true) }
    }

    static func addTodoFallback(_ q: String) -> CommandBarItem {
        CommandBarItem(id: "action:addTodo.query", kind: .action(.addTodo), title: "Add todo “\(q)”",
                       hints: [KeyHintSpec("↩", "add"), KeyHintSpec("⌘↩", "add another")])
    }
}
