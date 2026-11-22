import SwiftUI
import Observation
import HelmCore
import HelmUI

public enum CenterTab: Hashable, Sendable { case project, session(String) }

/// Static M2 session tabs (real sessions arrive with M3+).
public struct StaticSession: Identifiable, Equatable, Sendable {
    public var id: String, agent: AgentID, title: String, state: SessionState
    public static let samples = [
        StaticSession(id: "s1", agent: .claude, title: "Implement retry", state: .waiting),
        StaticSession(id: "s2", agent: .codex, title: "Callback tests", state: .working),
        StaticSession(id: "s3", agent: .claude, title: "Plan", state: .done),
    ]
}

/// Persisted pane layout (UserDefaults, JSON).
public struct ShellLayout: Codable, Equatable, Sendable {
    public var sidebarCollapsed = false
    public var sidebarWidth: CGFloat = Metrics.sidebar
    public var readerOpen = true
    public var readerFocus = false
    public var readerWidth: CGFloat = Metrics.reader
    public var dockOpen = false
    public static let sidebarRange: ClosedRange<CGFloat> = 200...420
    public static let readerRange: ClosedRange<CGFloat> = 320...720
    func clamped() -> ShellLayout {
        var l = self
        l.sidebarWidth = min(max(l.sidebarWidth, Self.sidebarRange.lowerBound), Self.sidebarRange.upperBound)
        l.readerWidth = min(max(l.readerWidth, Self.readerRange.lowerBound), Self.readerRange.upperBound)
        return l
    }
}

@MainActor @Observable
public final class ShellModel {
    public static let layoutKey = "helm.shell.layout.v1"
    public var layout: ShellLayout { didSet { if layout != oldValue { persist() } } }
    public var snapshot: SidebarSnapshot
    public var now: Int
    public var selectedProjectID: String?
    public var selectedTab: CenterTab = .session("s1")
    public var section = "projects"
    public var collapsedRepos: Set<String> = []
    public private(set) var projectReaderOpen = false   // Project tab: reader collapsed by default, opt-in, not persisted
    public private(set) var lastCommand: String?        // no-op stubs record themselves (tests / M5)
    public let sessions = StaticSession.samples
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var needsCursor = -1
    @ObservationIgnored private var observation: AnyObject?
    @ObservationIgnored private var store: HelmStore?

    public init(defaults: UserDefaults = .standard, snapshot: SidebarSnapshot = SidebarSnapshot(groups: [], needsYou: [], todos: []),
                now: Int = Int(Date().timeIntervalSince1970)) {
        self.defaults = defaults
        self.snapshot = snapshot
        self.now = now
        if let d = defaults.data(forKey: Self.layoutKey), let l = try? JSONDecoder().decode(ShellLayout.self, from: d) { layout = l.clamped() } else { layout = ShellLayout() }
        selectedProjectID = snapshot.groups.first?.live.first?.id
    }

    private func persist() { if let d = try? JSONEncoder().encode(layout) { defaults.set(d, forKey: Self.layoutKey) } }

    // MARK: layout
    public var readerVisible: Bool { selectedTab == .project ? projectReaderOpen : layout.readerOpen }
    public var readerFocused: Bool { readerVisible && layout.readerFocus }
    public func toggleSidebar() { layout.sidebarCollapsed.toggle() }
    public func toggleDock() { layout.dockOpen.toggle() }
    public func toggleReader() {
        if selectedTab == .project { projectReaderOpen.toggle() } else { layout.readerOpen.toggle() }
        if !readerVisible { layout.readerFocus = false }
    }
    public func toggleReaderFocus() {
        if !readerVisible { setReader(open: true); layout.readerFocus = true } else { layout.readerFocus.toggle() }
    }
    private func setReader(open: Bool) { if selectedTab == .project { projectReaderOpen = open } else { layout.readerOpen = open } }
    public func select(tab: CenterTab) { selectedTab = tab; if tab == .project { projectReaderOpen = false } }

    // MARK: selection / data
    public func select(projectID: String) {
        selectedProjectID = projectID
        if let g = snapshot.groups.first(where: { $0.live.contains { $0.id == projectID } }) { collapsedRepos.remove(g.id) }
    }
    public var selectedProject: (repo: Repo, row: SidebarSnapshot.ProjectRow)? {
        for g in snapshot.groups { if let r = g.live.first(where: { $0.id == selectedProjectID }) { return (g.repo, r) } }
        return nil
    }
    /// ⌘U: select the next project that needs you, cycling.
    @discardableResult public func jumpToNextNeedsYou() -> String? {
        let items = snapshot.needsYou
        guard !items.isEmpty else { return nil }
        needsCursor = (needsCursor + 1) % items.count
        select(projectID: items[needsCursor].projectId)
        return items[needsCursor].projectId
    }
    public func apply(_ s: SidebarSnapshot, now: Int = Int(Date().timeIntervalSince1970)) {
        snapshot = s; self.now = now
        if selectedProject == nil { selectedProjectID = s.groups.first?.live.first?.id }
    }

    // MARK: stubs (real behaviour: M5 / later)
    public func newProject() { lastCommand = "newProject" }
    public func newSession() { lastCommand = "newSession" }
    public func openCommandBar() { lastCommand = "commandBar" }
    public func splitCenter() { lastCommand = "split" }

    // MARK: store
    /// Loads and then observes the store; changes refresh the UI.
    public func attach(store: HelmStore) {
        self.store = store
        if let s = try? store.sidebarSnapshot(now: Int(Date().timeIntervalSince1970)) { apply(s) }
        observation = store.observeSidebar(now: { Int(Date().timeIntervalSince1970) }) { [weak self] s in
            Task { @MainActor in self?.apply(s) }
        }
    }
    public func loadSampleData() {
        try? store?.loadSampleData(now: Int(Date().timeIntervalSince1970))  // ponytail: errors swallowed, no error UI in M2
    }
}
