import Foundation
import WheelhouseCore

/// Everything a `ReaderModel` needs, bundled so ShellModel can create one per project lazily. The app wires the real ones;
/// `inert()` (fakes) is for tests and snapshots.
public struct ReaderServices: Sendable {
    public var grants: FileGrants
    public var probe: FileProbing
    public var loader: FileLoading
    public var watcher: any FileWatching   // shared; every model watches through its own endpoint of `hub`
    public var diffs: any DiffProviding
    public var urls: any URLOpening
    private let hub: FileWatchHub
    public init(grants: FileGrants, probe: FileProbing, loader: FileLoading, watcher: any FileWatching, diffs: any DiffProviding, urls: any URLOpening) {
        self.grants = grants; self.probe = probe; self.loader = loader; self.watcher = watcher; self.hub = FileWatchHub(base: watcher); self.diffs = diffs; self.urls = urls
    }
    public static func inert() -> ReaderServices {
        ReaderServices(grants: FileGrants(), probe: FakeFileProbe(), loader: FakeLoader(), watcher: FakeFileWatcher(),
                       diffs: FakeDiffProvider(), urls: FakeURLOpener())
    }
    @MainActor public func makeModel(clock: @escaping () -> Date = Date.init, log: ReaderLog = .init()) -> ReaderModel {
        ReaderModel(grants: grants, probe: probe, loader: loader, watcher: hub.endpoint(), diffs: diffs, urls: urls, clock: clock, log: log)
    }
}
