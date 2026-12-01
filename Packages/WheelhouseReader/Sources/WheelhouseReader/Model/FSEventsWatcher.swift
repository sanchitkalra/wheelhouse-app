import Foundation
import CoreServices

/// Real watcher (contract 5.1): one FSEventStream over the unique parent directories, file-level events, 50 ms latency, own serial queue.
/// The callback filters to the watched set; remove+create inside 200 ms (an atomic rename-over save) is reported as `modified`.
/// Lifetime: the stream context holds an unretained pointer to a `Box`; `stop()` (called from `watch` and `deinit`) invalidates the
/// stream and drains the queue before the box can go away.
public final class FSEventsWatcher: FileWatching, @unchecked Sendable {
    public let changes: AsyncStream<FileChange>
    private let continuation: AsyncStream<FileChange>.Continuation
    private let queue = DispatchQueue(label: "app.wheelhouse.reader.fsevents")
    private let box = Box()
    private var stream: FSEventStreamRef?   // touched only under `queue.sync`

    final class Box: @unchecked Sendable {
        var paths: Set<String> = [], pendingRemoval: Set<String> = [], gone: Set<String> = []   // all touched only on `queue`
        var emit: (FileChange) -> Void = { _ in }
        var queue: DispatchQueue = .main   // replaced by the watcher's own queue in init
    }

    public init() {
        (changes, continuation) = AsyncStream.makeStream(of: FileChange.self)
        let c = continuation
        box.emit = { c.yield($0) }; box.queue = queue
    }

    /// Replaces the watched set; idempotent (an unchanged set keeps the running stream).
    public func watch(_ canonicalPaths: Set<String>) {
        queue.sync {
            guard canonicalPaths != box.paths || (stream == nil && !canonicalPaths.isEmpty) else { return }
            stopLocked()
            box.paths = canonicalPaths; box.pendingRemoval = []; box.gone = box.gone.intersection(canonicalPaths)
            let dirs = Set(canonicalPaths.map { ($0 as NSString).deletingLastPathComponent })
            guard !dirs.isEmpty else { return }
            var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(box).toOpaque(), retain: nil, release: nil, copyDescription: nil)
            let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
            guard let s = FSEventStreamCreate(nil, { _, info, count, rawPaths, eventFlags, _ in
                guard let info else { return }
                let box = Unmanaged<Box>.fromOpaque(info).takeUnretainedValue()
                guard let paths = unsafeBitCast(rawPaths, to: NSArray.self) as? [String] else { return }
                for i in 0..<count { FSEventsWatcher.handle(paths[i], flags: eventFlags[i], box: box) }
            }, &ctx, Array(dirs) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.05, flags) else { return }
            FSEventStreamSetDispatchQueue(s, queue)
            FSEventStreamStart(s)
            stream = s
        }
    }

    private func stopLocked() {
        guard let s = stream else { return }
        FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s)
        stream = nil
    }

    /// Runs on `queue`.
    static func handle(_ reported: String, flags: FSEventStreamEventFlags, box: Box) {
        // FSEvents spells temp paths `/private/var/...`; a watched path may have been given as `/var/...`. Emit the spelling the caller used.
        let alt = reported.hasPrefix("/private/") ? String(reported.dropFirst(8)) : "/private" + reported
        guard let path = [reported, alt].first(where: { box.paths.contains($0) }) else { return }
        let goneFlags = FSEventStreamEventFlags(kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemRenamed)
        if flags & goneFlags != 0, !FileManager.default.fileExists(atPath: path) {
            // Only report the removal if the file is still gone after 200 ms: a rename-over save removes and recreates it.
            box.pendingRemoval.insert(path)
            box.queue.asyncAfter(deadline: .now() + 0.2) { [box] in
                guard box.pendingRemoval.remove(path) != nil, !FileManager.default.fileExists(atPath: path) else { return }
                box.gone.insert(path); box.emit(FileChange(path: path, kind: .removed))
            }
            return
        }
        box.pendingRemoval.remove(path)
        box.emit(FileChange(path: path, kind: box.gone.remove(path) != nil ? .created : .modified))
    }

    deinit {
        queue.sync { stopLocked() }
        continuation.finish()
    }
}
