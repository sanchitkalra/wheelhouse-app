import Foundation

/// Runs `git diff` per contract 5.2. TODO(owner A): the stub always reports `notImplemented`.
public struct GitDiffProvider: DiffProviding {
    public init() {}
    public func diff(path: String, worktree: String) async throws -> FileDiff { throw DiffError.notImplemented }
    public func hasChanges(path: String, worktree: String) async -> DiffAvailability { .unknown }
}
