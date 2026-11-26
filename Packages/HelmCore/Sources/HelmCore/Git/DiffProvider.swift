import Foundation

// M6 contract 5.2. Pure types + the provider protocol. Owner: A (types are fixed by the seam).

public struct DiffLine: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case context, add, del, meta }
    public var k: Kind
    public var o: Int?      // old line number
    public var n: Int?      // new line number
    public var t: String    // text without the leading +/-/space
    public init(k: Kind, o: Int? = nil, n: Int? = nil, t: String) { self.k = k; self.o = o; self.n = n; self.t = t }
}

public struct DiffHunk: Codable, Equatable, Sendable {
    public var header: String
    public var oldStart: Int, newStart: Int
    public var lines: [DiffLine]
    public init(header: String, oldStart: Int, newStart: Int, lines: [DiffLine]) {
        self.header = header; self.oldStart = oldStart; self.newStart = newStart; self.lines = lines
    }
}

public struct FileDiff: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case modified, added, deleted, renamed, unchanged }
    public var path: String
    public var oldPath: String?
    public var status: Status
    public var baseLabel: String   // "main"
    public var binary: Bool
    public var truncated: Bool
    public var hunks: [DiffHunk]
    public init(path: String, oldPath: String? = nil, status: Status = .unchanged, baseLabel: String, binary: Bool = false,
                truncated: Bool = false, hunks: [DiffHunk] = []) {
        self.path = path; self.oldPath = oldPath; self.status = status; self.baseLabel = baseLabel
        self.binary = binary; self.truncated = truncated; self.hunks = hunks
    }
}

public enum DiffError: Error, Equatable, Sendable { case notInWorktree, notARepo, gitFailed, timedOut, notImplemented }

/// `.changes` carries the base label ("main") for the Diff toggle's tooltip.
public enum DiffAvailability: Equatable, Sendable { case unknown, none, changes(baseLabel: String) }

public protocol DiffProviding: Sendable {
    /// `path` is canonical and must be inside `worktree`.
    func diff(path: String, worktree: String) async throws -> FileDiff
    func hasChanges(path: String, worktree: String) async -> DiffAvailability
}

/// In-memory provider for tests and snapshots.
public final class FakeDiffProvider: DiffProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _diffs: [String: FileDiff] = [:], _error: DiffError?, _calls: [String] = []
    public init() {}
    public var diffs: [String: FileDiff] { get { sync { _diffs } } set { sync { _diffs = newValue } } }
    public var failWith: DiffError? { get { sync { _error } } set { sync { _error = newValue } } }
    public var calls: [String] { sync { _calls } }
    public func diff(path: String, worktree: String) async throws -> FileDiff {
        let (d, e) = sync { _calls.append("diff \(path)"); return (_diffs[path], _error) }
        if let e { throw e }
        guard let d else { throw DiffError.notInWorktree }
        return d
    }
    public func hasChanges(path: String, worktree: String) async -> DiffAvailability {
        sync { _calls.append("has \(path)"); return _diffs[path].map { .changes(baseLabel: $0.baseLabel) } ?? .none }
    }
    private func sync<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
}
