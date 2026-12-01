import Foundation
import Observation
import WheelhouseCore

/// One per project (ShellModel keeps the map). Contract 4.3 / 4.4. Tabs are metadata; only the active tab's text is in memory.
/// Loading / watching / debounce live in `ReaderModel+Loading`, the web bridge in `ReaderModel+Bridge`.
@MainActor @Observable
public final class ReaderModel {
    public internal(set) var tabs: [ReaderTab] = []
    public internal(set) var activeID: String?
    /// Of the active markdown tab, filled by the bridge `outline` message.
    public var outline: [OutlineItem] = []
    /// Of the active HTML tab (drives the notice bar); nil otherwise.
    public internal(set) var htmlReport: HTMLReport?
    /// Bumped whenever the active tab's content was (re)loaded; the HTML preview reloads on it.
    public internal(set) var revision = 0

    @ObservationIgnored let grants: FileGrants
    @ObservationIgnored let probe: FileProbing
    @ObservationIgnored let loader: FileLoading
    @ObservationIgnored let watcher: any FileWatching
    @ObservationIgnored let diffs: any DiffProviding
    @ObservationIgnored let urls: any URLOpening
    @ObservationIgnored let clock: () -> Date
    @ObservationIgnored let log: ReaderLog
    /// Tunables (the contract fixes the defaults: 80 ms quiet, 200 ms max wait, 1.5 s to settle).
    @ObservationIgnored public var debouncer = Debouncer()
    @ObservationIgnored public var settleDelay: TimeInterval = 1.5
    @ObservationIgnored public var home = NSHomeDirectory()

    // Per-tab bookkeeping (not observed: views read `tabs`).
    @ObservationIgnored var tokens: [String: AssetToken] = [:]
    @ObservationIgnored var worktrees: [String: String] = [:]
    @ObservationIgnored var stale: Set<String> = []
    @ObservationIgnored var loadSeq: [String: Int] = [:]
    @ObservationIgnored var content: (id: String, text: String)?
    @ObservationIgnored var diff: (id: String, value: FileDiff)?
    @ObservationIgnored var reloadTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var settleTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored nonisolated(unsafe) var watchTask: Task<Void, Never>?
    @ObservationIgnored weak var bridge: (any ReaderBridge)?
    @ObservationIgnored var shown: (id: String, mode: ReaderViewMode)?

    public init(grants: FileGrants, probe: FileProbing, loader: FileLoading, watcher: any FileWatching, diffs: any DiffProviding,
                urls: any URLOpening, clock: @escaping () -> Date = Date.init, log: ReaderLog = .init()) {
        self.grants = grants; self.probe = probe; self.loader = loader; self.watcher = watcher; self.diffs = diffs
        self.urls = urls; self.clock = clock; self.log = log
        let changes = watcher.changes
        watchTask = Task { @MainActor [weak self] in
            for await c in changes { guard let self else { return }; self.apply(c) }
        }
    }
    deinit { watchTask?.cancel() }

    public var activeTab: ReaderTab? { tabs.first { $0.id == activeID } }
    public func tab(_ id: String) -> ReaderTab? { tabs.first { $0.id == id } }
    /// Token of the HTML preview's `wheelhouse-html://doc/<token>` (minted when the tab was opened by the user).
    public func token(for id: String) -> AssetToken? { tokens[id] }
    var watchedPaths: Set<String> { Set(tabs.map(\.path)) }

    /// Returns the tab id; `.web` / `.ignored` never create a tab. Every `OpenOrigin` is user-originated (there is no agent case, R3),
    /// so this is the only place a grant is minted.
    @discardableResult
    public func open(_ t: LinkTarget, origin: OpenOrigin, worktree: String?) -> String? {
        guard case .file(let path, let line, _) = t else { return nil }
        if let existing = tabs.first(where: { $0.path == path }) {
            activate(existing.id)
            if let line { requestLine(line, in: existing.id) }
            return existing.id
        }
        let kind = ContentKind.detect(path: path, size: Self.fileSize(path), head: Data())
        let id = UUID().uuidString
        var tab = ReaderTab(id: id, source: .file(path: path), kind: kind, openedAt: clock())
        tab.pendingLine = line
        switch kind {
        case .tooLarge: tab.load = .failed(.tooLarge)
        case .image: tab.load = .ready; tab.updatedAt = tab.openedAt
        default: break
        }
        let at = activeID.flatMap { a in tabs.firstIndex { $0.id == a } }.map { $0 + 1 } ?? tabs.count
        tabs.insert(tab, at: at)
        tokens[id] = grants.grant(canonicalPath: path)
        if let worktree { worktrees[id] = worktree }
        watcher.watch(watchedPaths)
        log.event("open", tabID: id, kind: Self.kindName(kind), path: path)
        activate(id)
        return id
    }

    /// Called after the last tab closes; the shell hides the reader pane then (nothing left to show).
    public var onEmpty: (() -> Void)?

    public func close(_ id: String) {
        guard let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        let path = tabs[i].path
        tabs.remove(at: i)
        grants.revoke(canonicalPath: path)
        tokens[id] = nil; worktrees[id] = nil; stale.remove(id); loadSeq[id] = nil
        reloadTasks[path]?.cancel(); reloadTasks[path] = nil; settleTasks[id]?.cancel(); settleTasks[id] = nil
        debouncer.fired(path)
        watcher.watch(watchedPaths)
        if content?.id == id { content = nil }
        if diff?.id == id { diff = nil }
        defer { if tabs.isEmpty { onEmpty?() } }
        guard activeID == id else { return }
        if tabs.isEmpty { activeID = nil; outline = []; htmlReport = nil; shown = nil; bridge?.send(.clear) }
        else { activeID = nil; activate(tabs[min(i, tabs.count - 1)].id) }   // the right neighbour, else the left one
    }

    public func activate(_ id: String) {
        guard let tab = tab(id) else { return }
        if activeID == id, content?.id == id { return }
        activeID = id
        outline = []; htmlReport = nil
        if content?.id != id { content = nil }
        shown = nil
        if bridge != nil { bridge?.send(.clear) }
        stale.remove(id)
        if case .image = tab.kind { showActive(); return }
        startLoad(id)
    }

    public func next() { step(1) }
    public func previous() { step(-1) }
    private func step(_ d: Int) {
        guard tabs.count > 1, let a = tabs.firstIndex(where: { $0.id == activeID }) else { return }
        activate(tabs[(a + d + tabs.count) % tabs.count].id)
    }

    public func setMode(_ m: ReaderViewMode, for id: String) {
        guard let i = tabs.firstIndex(where: { $0.id == id }), tabs[i].mode != m else { return }
        let available = ReaderTab.availableModes(kind: tabs[i].kind, hasDiff: { if case .changes = tabs[i].hasDiff { true } else { false } }())
        guard available.contains(m) else { return }
        tabs[i].mode = m; tabs[i].scrollY = 0; tabs[i].scrollFraction = 0
        if tabs[i].load == .failed(.diffUnavailable), m != .diff { tabs[i].load = .ready }
        guard id == activeID else { return }
        if m == .diff { loadDiff(id) } else { showActive() }
    }

    /// From the bridge; no side effects.
    public func recordScroll(tabID: String, y: Double, fraction: Double) {
        guard let i = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        tabs[i].scrollY = y; tabs[i].scrollFraction = fraction
    }

    /// Tabs are per project: closes them all.
    public func clear(project: String) { for t in tabs { close(t.id) } }

    func mutate(_ id: String, _ f: (inout ReaderTab) -> Void) {
        guard let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        f(&tabs[i])
    }
    func requestLine(_ line: Int, in id: String) {
        mutate(id) { $0.pendingLine = line }
        if id == activeID, shown?.id == id, let tab = tab(id), tab.load == .ready {
            mutate(id) { $0.pendingLine = nil }
            bridge?.send(.scrollTo(ScrollTo(tabId: id, line: line)))
        }
    }
    static func fileSize(_ path: String) -> Int { ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int) ?? 0 }
    static func kindName(_ k: ContentKind) -> String {
        switch k { case .markdown: "markdown"; case .html: "html"; case .image: "image"; case .code: "code"; case .binary: "binary"; case .tooLarge: "tooLarge" }
    }
}
