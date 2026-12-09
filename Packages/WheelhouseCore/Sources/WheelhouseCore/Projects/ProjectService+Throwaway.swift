import Foundation

// Contract mt.md section 2. TODO(A): implement; move into ProjectService.swift if preferred.
extension ProjectService {
    public func ensureThrowaway(repoId: String) async throws -> Project {
        throw StoreError.notFound(repoId)   // TODO(A)
    }
    public func mainCheckoutStatus(repoId: String) async -> WorktreeStatus {
        WorktreeStatus(health: .repoMissing)   // TODO(A)
    }
}
