import SwiftUI
import Observation
import os
import WheelhouseCore
import WheelhouseUI
import WheelhouseReader

public enum CenterTab: Hashable, Sendable { case project, session(String) }

/// Static M2 session tabs (real sessions arrive with M3+).
public struct StaticSession: Identifiable, Equatable, Sendable {
    public var id: String, agent: AgentID, title: String, state: SessionState
    /// Canvas sample (snapshots/previews only); the live app starts with no sessions.
    public static let samples = [
        StaticSession(id: "s1", agent: .claude, title: "Implement retry", state: .waiting),
        StaticSession(id: "s2", agent: .codex, title: "Callback tests", state: .working),
        StaticSession(id: "s3", agent: .claude, title: "Plan", state: .done),
    ]
}

/// Persisted pane layout (UserDefaults, JSON).
public struct ShellLayout: Equatable, Sendable {
    public var sidebarCollapsed = false
    public var sidebarWidth: CGFloat = Metrics.sidebar
    public var readerOpen = true   // the session slot is not hidden; focus / full are transient and relaunch as side (m6 4.6)
    public var readerWidth: CGFloat = Metrics.reader
    public var dockOpen = false
    public static let sidebarRange: ClosedRange<CGFloat> = 200...420
    public static let readerRange: ClosedRange<CGFloat> = 320...720
    public init(sidebarCollapsed: Bool = false, sidebarWidth: CGFloat = Metrics.sidebar, readerOpen: Bool = true,
                readerWidth: CGFloat = Metrics.reader, dockOpen: Bool = false) {
        self.sidebarCollapsed = sidebarCollapsed; self.sidebarWidth = sidebarWidth; self.readerOpen = readerOpen
        self.readerWidth = readerWidth; self.dockOpen = dockOpen
    }
    func clamped() -> ShellLayout {
        var l = self
        l.sidebarWidth = min(max(l.sidebarWidth, Self.sidebarRange.lowerBound), Self.sidebarRange.upperBound)
        l.readerWidth = min(max(l.readerWidth, Self.readerRange.lowerBound), Self.readerRange.upperBound)
        return l
    }
}

/// Tolerant decode (missing/new fields).
extension ShellLayout: Codable {
    enum CodingKeys: String, CodingKey { case sidebarCollapsed, sidebarWidth, readerOpen, readerWidth, dockOpen }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(sidebarCollapsed: try c.decodeIfPresent(Bool.self, forKey: .sidebarCollapsed) ?? false,
                  sidebarWidth: try c.decodeIfPresent(CGFloat.self, forKey: .sidebarWidth) ?? Metrics.sidebar,
                  readerOpen: try c.decodeIfPresent(Bool.self, forKey: .readerOpen) ?? true,
                  readerWidth: try c.decodeIfPresent(CGFloat.self, forKey: .readerWidth) ?? Metrics.reader,
                  dockOpen: try c.decodeIfPresent(Bool.self, forKey: .dockOpen) ?? false)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(sidebarCollapsed, forKey: .sidebarCollapsed); try c.encode(sidebarWidth, forKey: .sidebarWidth)
        try c.encode(readerOpen, forKey: .readerOpen); try c.encode(readerWidth, forKey: .readerWidth); try c.encode(dockOpen, forKey: .dockOpen)
    }
}

private let log = Logger(subsystem: "app.wheelhouse", category: "shell")

@MainActor @Observable
public final class ShellModel {
    public static let layoutKey = "wheelhouse.shell.layout.v1"
    public var layout: ShellLayout { didSet { if layout != oldValue && !resizing { persist() }; if layout.readerOpen != oldValue.readerOpen { syncSessionSlotFromLayout() } } }
    public var snapshot: SidebarSnapshot
    public var now: Int
    public var selectedProjectID: String? { didSet { if oldValue != selectedProjectID { swapDockState(from: oldValue); syncTabs(selectFirst: true); reloadProjectData() } } }
    /// Dock open/minimised per project (in memory; a project never opened starts minimised). `layout.dockOpen` is the selected project's value.
    private var dockOpenByProject: [String: Bool] = [:]
    private func swapDockState(from old: String?) {
        guard let old else { return }   // first selection (launch): keep the persisted value
        dockOpenByProject[old] = layout.dockOpen
        layout.dockOpen = selectedProjectID.flatMap { dockOpenByProject[$0] } ?? false
    }
    public var selectedTab: CenterTab
    public var section = "projects"
    public var collapsedRepos: Set<String> = []
    public var isFullScreen = false                     // traffic lights are hidden in full screen; not persisted
    public internal(set) var lastCommand: String?        // no-op stubs record themselves (tests / M5)
    public let sessions: [StaticSession]
    public var center: CenterLayout   // centre tabs / split panes (SplitLayout.swift); selectedTab follows center.selected
    public var updater: (any UpdateChecking)?          // nil in snapshots/previews and Debug builds
    public var updateAvailable = false                 // set by the app's updater: title-bar badge
    public var runningAgentCount: Int { manager?.running.count ?? 0 }
    public internal(set) var manager: SessionManager?   // nil in snapshots/previews (static sessions only)
    public var hooksSheetOpen = false
    public var agentPickerOpen = false { didSet { if !agentPickerOpen { agentPickerPrompt = nil; agentPickerPromptProjectID = nil; agentPickerThrowawayRepoID = nil } } }   // ⌘T / `+`: choose the agent (and bypass) for a new session
    public var agentPickerPromptProjectID: String?           // the prompt belongs to this project only (menu shortcuts can change the selection under the sheet)
    public var agentPickerThrowawayRepoID: String?           // M-T: picker target is this repo's throwaway; reset when the picker closes
    public var movePicker: MoveSessionRequest?               // M-T: "Move to project…" sheet
    public var throwawayCheckout: ThrowawayCheckout?         // M-T: main-checkout path and status for the chip
    public var agentPickerPrompt: String?                    // M4c: "Run todo" opens the picker with the todo text as the first prompt
    public var runPickerTodoID: String?                      // M4c: unlinked todo whose "Run in which project?" popover is open
    public internal(set) var installedAgents: [AgentID: String]?   // nil until detection finishes
    /// ⌘T / ⌘1–9 / ⌘W while a dock shell has focus: CenterView (owner of the shell tabs) performs it on the dock.
    public struct DockCommand: Equatable { public enum Kind: Equatable { case new, close, reopen, select(Int) }; var seq: Int; var kind: Kind }
    public var dockCommand = DockCommand(seq: 0, kind: .new)
    public var dockFocusTick = 0   // ⌘`: CenterView focuses the selected dock shell (creating one if needed)
    @ObservationIgnored var resizing = false   // true during a divider drag; persist on end
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var needsCursor = -1
    @ObservationIgnored private var observation: AnyObject?
    @ObservationIgnored var store: WheelhouseStore?
    // M4 projects (ShellModel+Projects.swift)
    public var projectService: ProjectService?          // nil in snapshots
    public var folderPicker: (any FolderPicking)?
    public var newProjectSheet: NewProjectModel?       // non-nil = the sheet is presented (renamed: `newProject()` is the command)
    public var viewedArchivedID: String? { didSet { if oldValue != viewedArchivedID { reloadProjectData() } } }
    public var overview: ProjectOverview?
    public var inspection: ProjectInspection?
    public var pullRequests: PullRequestResult?         // nil = loading
    public var archiveConfirm: ArchiveConfirm?
    public var archiveViewOpen = false                  // M4b: ArchiveView covers the centre area (ShellModel+Archive.swift)
    public var archiveScopeRepoID: String?              // repo whose group the Archive view highlights first
    public var projectError: String?                    // typed failure shown inside the health banner
    public var defaultBranchName: String?               // for "Recreate from <default>"
    // MARK: M6 reader (ShellModel+Reader.swift). The old readerOpen/readerFocus/projectReaderOpen/readerDocPath are replaced by these in M6 phase 3.
    @ObservationIgnored public var readerModels: [String: ReaderModel] = [:]    // by project id (lazily created, possibly while a view updates: not observed), lazily created
    public var readerSessionSlot = ReaderSizeState(size: .side) { didSet { readerSlotChanged(from: oldValue, session: true) } }   // persisted as ShellLayout.readerOpen (size != hidden)
    public var readerProjectSlot = ReaderSizeState() { didSet { readerSlotChanged(from: oldValue, session: false) } }              // default hidden, never persisted
    public internal(set) var readerCoveredFrom: ReaderSize = .side   // last non-full size: the geometry full mode keeps under the overlay (R6)
    public internal(set) var readerHasFocus = false                  // first responder is the reader web view (KeyContext.reader)
    @ObservationIgnored var readerReturnFocus: String?               // terminal that had focus when full began (R7)
    @ObservationIgnored var readerBound: String?                     // project whose ReaderModel the web view currently shows
    @ObservationIgnored var needsYouAnnounced = 0
    public var readerOutlineOpen = false                             // ⌘⇧O popover
    public var readerWebHost: WebReaderHost?                      // single reader WKWebView, retained here (R6)
    @ObservationIgnored public var readerServices = ReaderServices.inert()   // the app wires the real ones
    @ObservationIgnored var git: (any GitWorktree)?
    @ObservationIgnored var pullRequestSource: (any PullRequestSource)?
    @ObservationIgnored var inspectionTask: Task<Void, Never>?
    @ObservationIgnored var checkoutTask: Task<Void, Never>?
    // MARK: M5 approvals (ShellModel+Approvals.swift)
    public let approvals = ApprovalCenter()
    public var rulesSheetOpen = false
    var permissionRequests: [String: PermissionRequestInfo] = [:]   // waiting session -> its latest permission request (raw command), see refreshPermissionRequests
    @ObservationIgnored var approvalVisibleKey: String?   // what the approve key would act on, if it were pressed now (rearm bookkeeping)
    @ObservationIgnored var approvalTrackGen = 0
    public var alwaysAllow: AlwaysAllowRequest?          // non-nil = the "Always allow this exact command?" sheet is presented
    // MARK: M5 command bar (ShellModel+CommandBar.swift)
    public let commandBar = CommandBarModel()
    @ObservationIgnored public var commandBarPresenter: (any CommandBarPresenting)? { didSet { commandBarPresenter?.onFocusFallback = { [weak self] in self?.focusSelectedTerminal() }; trackApprovalVisibility() } }
    @ObservationIgnored let commandBarSupport = CommandBarSupport()   // caches + observation bookkeeping (extensions cannot store)

    public init(defaults: UserDefaults = .standard, sessions: [StaticSession] = [], snapshot: SidebarSnapshot = SidebarSnapshot(groups: [], needsYou: [], todos: []),
                now: Int = Int(Date().timeIntervalSince1970)) {
        self.defaults = defaults
        self.sessions = sessions
        let first: CenterTab = sessions.first.map { .session($0.id) } ?? .project
        selectedTab = first
        center = CenterLayout(tabs: sessions.map { .session($0.id) }, panes: [first])
        self.snapshot = snapshot
        self.now = now
        if let d = defaults.data(forKey: Self.layoutKey), let l = try? JSONDecoder().decode(ShellLayout.self, from: d) { layout = l.clamped() } else { layout = ShellLayout() }
        readerSessionSlot = ReaderSizeState(size: layout.readerOpen ? .side : .hidden)
        selectedProjectID = snapshot.firstSelectableProjectID
        startCommandBarTracking()
        trackApprovalVisibility()
    }

    func endResize() { resizing = false; persist() }
    private func persist() { if let d = try? JSONEncoder().encode(layout) { defaults.set(d, forKey: Self.layoutKey) } }

    // MARK: layout
    public func toggleSidebar() { layout.sidebarCollapsed.toggle() }
    /// ⌘J: opening moves focus into the dock, closing hands it back to the agent.
    public func toggleDock() { leaveFull(); layout.dockOpen.toggle(); if layout.dockOpen { dockFocusTick += 1 } else { focusSelectedTerminal() } }
    public func select(tab: CenterTab) { leaveFull(); closeArchiveView(); center.select(tab); selectedTab = tab; if tab == .project { readerProjectSlot = ReaderSizeState() }; focusSelectedTerminal() }   // Project tab: reader collapsed, opt-in

    // MARK: selection / data
    public func select(projectID: String) {
        leaveFull()
        closeArchiveView()
        viewedArchivedID = nil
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
        let item = items[needsCursor]
        select(projectID: item.projectId)
        if manager?.sessions[item.id] != nil { select(tab: .session(item.id)) }   // the waiting session's tab, terminal focused
        return item.projectId
    }
    public func apply(_ s: SidebarSnapshot, now: Int = Int(Date().timeIntervalSince1970)) {
        snapshot = s; self.now = now
        defer { rebuildOverview(); refreshPermissionRequests() }
        // a throwaway row is never deleted, so a snapshot without it is stale (taken before ensureThrowaway committed): keep the selection
        if selectedProject == nil, !(selectedProjectID.map { Throwaway.isThrowaway(projectID: $0) } ?? false) { selectedProjectID = s.firstSelectableProjectID }
    }

    // MARK: stubs (real behaviour: M5 / later)
    /// ⌘T: a new shell when the dock has focus, else the agent picker.
    public func newSession() { lastCommand = "newSession"; if dockHasFocus { sendDock(.new) } else { openAgentPicker() } }
    public func splitCenter() { lastCommand = "split"; center.toggleSplit(); select(tab: center.selected) }

    // MARK: store
    /// Re-reads the store (wheelhoused writes from another process, so GRDB observation alone misses it).
    public func refresh() {
        guard let store else { return }
        do { apply(try store.sidebarSnapshot(now: Int(Date().timeIntervalSince1970))) }
        catch { log.error("refresh failed: \(error.localizedDescription, privacy: .public)") }
        manager?.refresh()
        syncTabs()
    }
    /// Loads and then observes the store; changes refresh the UI.
    public func attach(store: WheelhouseStore) {
        self.store = store
        do { apply(try store.sidebarSnapshot(now: Int(Date().timeIntervalSince1970))) }
        catch { log.error("initial sidebar load failed: \(error.localizedDescription, privacy: .public)") }
        observation = store.observeSidebar(now: { Int(Date().timeIntervalSince1970) }) { [weak self] s in
            Task { @MainActor in self?.apply(s) }
        }
        reloadProjectData()
    }
    #if DEBUG
    public func loadSampleData() {
        do { try store?.loadSampleData(now: Int(Date().timeIntervalSince1970)) }
        catch { log.error("loadSampleData failed: \(error.localizedDescription, privacy: .public)") }
    }
    #endif
}
