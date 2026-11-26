import Foundation
import Observation
import HelmCore

/// One per project (ShellModel keeps the map). Contract 4.3 / 4.4. TODO(owner C): every method is a stub.
@MainActor @Observable
public final class ReaderModel {
    public private(set) var tabs: [ReaderTab] = []
    public private(set) var activeID: String?
    /// Of the active markdown tab, filled by the bridge `outline` message.
    public var outline: [OutlineItem] = []

    @ObservationIgnored let grants: FileGrants
    @ObservationIgnored let probe: FileProbing
    @ObservationIgnored let loader: FileLoading
    @ObservationIgnored let watcher: any FileWatching
    @ObservationIgnored let diffs: any DiffProviding
    @ObservationIgnored let urls: any URLOpening
    @ObservationIgnored let clock: () -> Date
    @ObservationIgnored let log: ReaderLog

    public init(grants: FileGrants, probe: FileProbing, loader: FileLoading, watcher: any FileWatching, diffs: any DiffProviding,
                urls: any URLOpening, clock: @escaping () -> Date = Date.init, log: ReaderLog = .init()) {
        self.grants = grants; self.probe = probe; self.loader = loader; self.watcher = watcher; self.diffs = diffs
        self.urls = urls; self.clock = clock; self.log = log
    }

    public var activeTab: ReaderTab? { tabs.first { $0.id == activeID } }

    /// Returns the tab id; `.web` / `.ignored` never create a tab.
    @discardableResult
    public func open(_ t: LinkTarget, origin: OpenOrigin, worktree: String?) -> String? { nil }
    public func close(_ id: String) {}
    public func activate(_ id: String) {}
    public func next() {}
    public func previous() {}
    public func setMode(_ m: ReaderViewMode, for id: String) {}
    /// From the bridge; no side effects.
    public func recordScroll(tabID: String, y: Double, fraction: Double) {}
    /// From the watcher (tests call it directly).
    public func apply(_ c: FileChange) {}
    /// Tabs are per project.
    public func clear(project: String) {}
}
