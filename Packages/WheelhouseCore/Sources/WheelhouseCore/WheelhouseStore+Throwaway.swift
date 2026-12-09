import Foundation

public enum MoveSessionError: Error, Equatable, Sendable { case notInThrowaway, notTopLevel, wrongRepo, targetNotLive, targetIsThrowaway }

// Contract mt.md section 1. TODO(A): implement both (one write transaction each).
extension WheelhouseStore {
    @discardableResult public func ensureThrowaway(repoId: String, now: Int) throws -> Project {
        throw StoreError.notFound(repoId)   // TODO(A)
    }
    public func moveSession(id: String, toProject: String, now: Int) throws {
        throw MoveSessionError.notInThrowaway   // TODO(A)
    }
}
