import Foundation

public struct FileChange: Equatable, Sendable {
    public enum Kind: Sendable { case modified, created, removed }
    public var path: String
    public var kind: Kind
    public init(path: String, kind: Kind) { self.path = path; self.kind = kind }
}

public protocol FileWatching: AnyObject, Sendable {
    /// Replaces the watched set; idempotent.
    func watch(_ canonicalPaths: Set<String>)
    /// Coalescing is the model's job (4.5).
    var changes: AsyncStream<FileChange> { get }
}

/// Test watcher: `send(_:)` delivers a change to `changes`; `watched` is the last set passed to `watch`.
public final class FakeFileWatcher: FileWatching, @unchecked Sendable {
    public let changes: AsyncStream<FileChange>
    private let continuation: AsyncStream<FileChange>.Continuation
    private let lock = NSLock()
    private var _watched: Set<String> = []
    public init() { (changes, continuation) = AsyncStream.makeStream(of: FileChange.self) }
    public var watched: Set<String> { lock.lock(); defer { lock.unlock() }; return _watched }
    public func watch(_ canonicalPaths: Set<String>) { lock.lock(); _watched = canonicalPaths; lock.unlock() }
    public func send(_ c: FileChange) { continuation.yield(c) }
    deinit { continuation.finish() }
}
