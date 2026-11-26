import Foundation

/// One real watcher shared by every project's `ReaderModel`: an `AsyncStream` can have only one consumer, and `watch(_:)` replaces
/// the whole set, so each model gets an endpoint with its own set and stream; the hub watches the union and routes by path.
public final class FileWatchHub: @unchecked Sendable {
    private let base: any FileWatching
    private let lock = NSLock()
    private var endpoints: [ObjectIdentifier: Weak] = [:]
    private var pump: Task<Void, Never>?

    final class Weak { weak var value: Endpoint?; init(_ v: Endpoint) { value = v } }

    public init(base: any FileWatching) {
        self.base = base
        let changes = base.changes
        pump = Task { [weak self] in
            for await c in changes { guard let self else { return }; self.route(c) }
        }
    }
    deinit { pump?.cancel() }

    public func endpoint() -> any FileWatching {
        let e = Endpoint(hub: self)
        lock.lock(); endpoints[ObjectIdentifier(e)] = Weak(e); lock.unlock()
        return e
    }

    private func route(_ c: FileChange) {
        lock.lock(); let live = endpoints.values.compactMap(\.value); lock.unlock()
        for e in live where e.watches(c.path) { e.continuation.yield(c) }
    }
    fileprivate func recompute() {
        lock.lock()
        endpoints = endpoints.filter { $0.value.value != nil }
        let union = endpoints.values.compactMap(\.value).reduce(into: Set<String>()) { $0.formUnion($1.set) }
        lock.unlock()
        base.watch(union)
    }

    final class Endpoint: FileWatching, @unchecked Sendable {
        let changes: AsyncStream<FileChange>
        let continuation: AsyncStream<FileChange>.Continuation
        private let lock = NSLock()
        private var paths: Set<String> = []
        private weak var hub: FileWatchHub?
        init(hub: FileWatchHub) { self.hub = hub; (changes, continuation) = AsyncStream.makeStream(of: FileChange.self) }
        var set: Set<String> { lock.lock(); defer { lock.unlock() }; return paths }
        func watches(_ p: String) -> Bool { set.contains(p) }
        func watch(_ canonicalPaths: Set<String>) { lock.lock(); paths = canonicalPaths; lock.unlock(); hub?.recompute() }
        deinit { continuation.finish(); hub?.recompute() }
    }
}
