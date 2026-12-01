import Foundation

/// Pure centre-area model: tab list (Project always first), 1...2 side-by-side panes, focus and divider position.
/// ponytail: lives in WheelhouseShell (not WheelhouseTerminal) so WheelhouseShell needs no WheelhouseTerminal dependency; it is GhosttyKit-free anyway.
public struct CenterLayout: Equatable, Sendable {
    public static let fractionRange: ClosedRange<Double> = 0.2...0.8
    public private(set) var tabs: [CenterTab]
    /// Tabs shown side by side. A pane may hold a tab-less item (a subagent session).
    public private(set) var panes: [CenterTab]
    public private(set) var focusedPane: Int
    public var splitFraction: Double { didSet { splitFraction = Self.clamp(splitFraction) } }

    public init(tabs: [CenterTab] = [.project], panes: [CenterTab]? = nil, focusedPane: Int = 0, splitFraction: Double = 0.5) {
        var seen = Set<CenterTab>([.project])
        self.tabs = [.project] + tabs.filter { seen.insert($0).inserted }
        let p = Array((panes ?? [.project]).prefix(2))
        self.panes = p.isEmpty ? [.project] : p
        self.focusedPane = min(max(focusedPane, 0), self.panes.count - 1)
        self.splitFraction = Self.clamp(splitFraction)
    }
    static func clamp(_ f: Double) -> Double { min(max(f, fractionRange.lowerBound), fractionRange.upperBound) }

    public var selected: CenterTab { panes[focusedPane] }
    public var isSplit: Bool { panes.count == 2 }

    public mutating func addTab(_ tab: CenterTab) { if !tabs.contains(tab) { tabs.append(tab) } }

    /// Focus the pane already showing `tab`, else show it in the focused pane.
    @discardableResult public mutating func select(_ tab: CenterTab) -> Bool {
        if let i = panes.firstIndex(of: tab) { focusedPane = i; return true }
        guard tabs.contains(tab) else { return false }
        panes[focusedPane] = tab
        return true
    }
    /// ⌘1–⌘9: the nth tab (1-based; Project is 1).
    @discardableResult public mutating func select(number n: Int) -> Bool {
        guard n >= 1, n <= tabs.count else { return false }
        return select(tabs[n - 1])
    }
    /// ⌘\: split (new pane shows the next tab not already visible, and takes focus) or collapse to the focused pane. Max 2 panes.
    public mutating func toggleSplit() {
        if isSplit { panes = [selected]; focusedPane = 0; return }
        let at = tabs.firstIndex(of: selected) ?? 0
        let rotated = tabs[(at + 1)...] + tabs[..<(at + 1)]
        guard let next = rotated.first(where: { !panes.contains($0) }) else { return }
        panes.append(next); focusedPane = 1
    }
    public mutating func focusPane(_ i: Int) { if panes.indices.contains(i) { focusedPane = i } }
    /// Project cannot be closed. A closed tab's pane collapses (split) or falls back to the previous tab.
    public mutating func closeTab(_ tab: CenterTab) {
        guard tab != .project, let i = tabs.firstIndex(of: tab) else { return }
        tabs.remove(at: i)
        guard let p = panes.firstIndex(of: tab) else { return }
        if isSplit { panes = [panes[1 - p]]; focusedPane = 0 } else { panes = [tabs[max(i - 1, 0)]] }
    }
    /// Keeps tabs in step with the live session list (adds new, drops gone).
    public mutating func reconcile(sessionIDs: [String]) {
        let live = Set(sessionIDs.map(CenterTab.session))
        for t in tabs where t != .project && !live.contains(t) { closeTab(t) }
        sessionIDs.forEach { addTab(.session($0)) }
    }
}
