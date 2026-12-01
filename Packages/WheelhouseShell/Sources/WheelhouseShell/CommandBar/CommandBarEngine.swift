import Foundation
import WheelhouseCore
import WheelhouseUI

/// Pure ranking of the command bar (docs/contracts/m5.md 2.3-2.5). No I/O, no AppKit.
public enum CommandBarEngine {
    public static let needsCap = 4, jumpCap = 8, jumpExpandedCap = 30
    static let canonical: [CommandBarSection] = [.needsYou, .actions, .jump]

    /// A row plus what the matcher sees (title is `item.title`; `keywords` is the half-weight subtitle).
    struct Cand { var item: CommandBarItem; var keywords: String?; var recency = 0; var bias = 0 }

    /// `expanded`: sections whose `+N more` row was opened (needsYou: all rows, jump: up to 30).
    public static func results(query: String, scope: CommandBarScope, context c: CommandBarContext,
                               expanded: Set<CommandBarSection> = []) -> CommandBarResults {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var needs: [CommandBarItem] = [], actions: [CommandBarItem] = [], recent: [CommandBarItem] = [], jump: [CommandBarItem] = []
        var best: [CommandBarSection: Int] = [:]

        if scope == .jump {
            jump = jumpItems(q, c, expanded: expanded, liveOnly: q.isEmpty, best: &best)
            return CommandBarResults(sections: [(.jump, jump)])
        }
        if q.isEmpty {
            needs = capped(c.needsYou.map { needsCand($0, c.now) }.map(\.item), cap: needsCap, section: .needsYou, expanded: expanded)
            actions = actionCands(q, c).map(\.item)
            recent = recentItems(c)
            return CommandBarResults(sections: [(.needsYou, needs), (.actions, actions), (.recent, recent)].filter { !$0.1.isEmpty })
        }
        let ranked = rank(c.needsYou.map { needsCand($0, c.now) }, q)
        needs = ranked.map(\.0); best[.needsYou] = ranked.first?.1
        let acts = rank(actionCands(q, c), q)
        actions = acts.map(\.0) + [addTodoFallback(q)]; best[.actions] = acts.first?.1 ?? 0
        jump = jumpItems(q, c, expanded: expanded, liveOnly: false, best: &best)
        var rest = [(CommandBarSection.actions, actions), (.jump, jump)].filter { !$0.1.isEmpty }
        // attention first, then by the best score; ties in canonical order (the sort is stable)
        rest = rest.enumerated().sorted { (best[$0.element.0] ?? 0, -$0.offset) > (best[$1.element.0] ?? 0, -$1.offset) }.map(\.element)
        return CommandBarResults(sections: ((needs.isEmpty ? [] : [(.needsYou, needs)]) + rest))
    }

    // MARK: ranking
    /// Filters by the query (AND over tokens) and orders: score desc, recency desc, shorter title, title (case-insensitive), id.
    static func rank(_ cands: [Cand], _ q: String) -> [(CommandBarItem, Int)] {
        let prepared = FuzzyMatcher.Prepared(q)
        return cands.compactMap { c -> (Cand, Int)? in
            FuzzyMatcher.score(prepared, title: c.item.title, subtitle: c.keywords).map { (c, $0 + c.bias) }
        }.sorted { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            if a.0.recency != b.0.recency { return a.0.recency > b.0.recency }
            let (x, y) = (a.0.item, b.0.item)
            if x.title.unicodeScalars.count != y.title.unicodeScalars.count { return x.title.unicodeScalars.count < y.title.unicodeScalars.count }
            let (lx, ly) = (x.title.lowercased(), y.title.lowercased())
            return lx != ly ? lx < ly : x.id < y.id
        }.map { ($0.0.item, $0.1) }
    }

    static func capped(_ items: [CommandBarItem], cap: Int, section: CommandBarSection, expanded: Set<CommandBarSection>) -> [CommandBarItem] {
        guard items.count > cap, !expanded.contains(section) else { return items }
        return Array(items.prefix(cap)) + [moreRow(section, hidden: items.count - cap)]
    }
    static func moreRow(_ s: CommandBarSection, hidden: Int) -> CommandBarItem {
        CommandBarItem(id: "more:\(s.rawValue)", kind: .more(s, hidden: hidden), title: "+\(hidden) more", hints: [KeyHintSpec("↩", "show")])
    }

    // MARK: needs you
    static func needsCand(_ r: NeedsYouRow, _ now: Int) -> Cand {
        let tool: String? = switch r.kind { case .approvable(let p): p.tool; case .permission(let i): i?.tool; case .asked: nil }
        let sub = tool == nil ? r.reasonText : [r.sessionTitle, tool].compactMap { $0 }.joined(separator: " · ")
        let hints = r.isApprovable ? [KeyHintSpec("⌘↩", "approve"), KeyHintSpec("↩", "review")] : [KeyHintSpec("↩", "review")]
        let item = CommandBarItem(id: "needs:\(r.id)", kind: .needsYou(r), title: r.projectName, subtitle: sub,
                                  trailing: r.isApprovable ? nil : RelativeAge.string(since: r.since, now: now),
                                  badge: r.isApprovable ? "allowlisted" : nil, hints: hints)
        return Cand(item: item, keywords: (r.sessionTitle ?? "") + " " + r.reasonText, recency: r.since)
    }

    // MARK: recent / jump
    static func recentItems(_ c: CommandBarContext) -> [CommandBarItem] {
        let inNeeds = Set(c.needsYou.map(\.projectId))
        return c.live.filter { $0.id != c.selected?.id && !inNeeds.contains($0.id) }
            .sorted { ($0.lastActiveAt, $1.id) > ($1.lastActiveAt, $0.id) }.prefix(2).map { projectItem($0, now: c.now) }
    }

    static func projectItem(_ p: IndexedProject, now: Int) -> CommandBarItem {
        CommandBarItem(id: "project:\(p.id)", kind: .project(p), title: p.name, subtitle: p.repoName,
                       trailing: RelativeAge.string(since: p.lastActiveAt, now: now), badge: p.archived ? "Archived" : nil,
                       hints: p.archived ? [KeyHintSpec("↩", "view"), KeyHintSpec("⌘↩", "resume")] : [KeyHintSpec("↩", "open"), KeyHintSpec("⌘↩", "resume last")])
    }
    static func sessionItem(_ s: IndexedSession, now: Int) -> CommandBarItem {
        CommandBarItem(id: "session:\(s.id)", kind: .session(s), title: s.title, subtitle: s.projectName,
                       trailing: RelativeAge.string(since: s.lastEventAt, now: now), hints: [KeyHintSpec("↩", "open")])
    }

    /// Scope `.jump` with an empty query: every live project in recency order, no cap. Otherwise top 8 (30 expanded) + `+N more`.
    static func jumpItems(_ q: String, _ c: CommandBarContext, expanded: Set<CommandBarSection>, liveOnly: Bool, best: inout [CommandBarSection: Int]) -> [CommandBarItem] {
        var cands = c.live.map { Cand(item: projectItem($0, now: c.now), keywords: $0.repoName, recency: $0.lastActiveAt, bias: 30) }
        if !liveOnly {
            cands += c.sessions.map { Cand(item: sessionItem($0, now: c.now), keywords: $0.projectName, recency: $0.lastEventAt, bias: 10) }
            cands += c.archived.map { Cand(item: projectItem($0, now: c.now), keywords: $0.repoName, recency: $0.lastActiveAt) }
        }
        let ranked = q.isEmpty ? cands.sorted { ($0.recency, $1.item.id) > ($1.recency, $0.item.id) }.map { ($0.item, 0) } : rank(cands, q)
        best[.jump] = ranked.first?.1
        if liveOnly { return ranked.map(\.0) }
        let cap = expanded.contains(.jump) ? jumpExpandedCap : jumpCap
        let items = ranked.map(\.0)
        return items.count > cap ? Array(items.prefix(cap)) + [moreRow(.jump, hidden: items.count - cap)] : items
    }
}
