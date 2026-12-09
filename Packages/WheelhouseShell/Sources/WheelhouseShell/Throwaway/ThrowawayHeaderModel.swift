import Foundation
import WheelhouseCore

/// What the project header shows for a throwaway (contract section 5): main checkout path, the CURRENT branch from inspection
/// (never `project.branch`, which is NULL), no docs, no worktree or PR features, no Archive.
struct ThrowawayHeaderModel: Equatable {
    var badge = "Throwaway"
    var checkout: String        // "Main checkout ~/code/payments-service"
    var branch: String?         // nil until inspection is loaded or when detached
    var showsArchive: Bool { false }
    var showsRename: Bool { false }
    var showsDocs: Bool { false }
    init(repo: Repo, inspection: ProjectInspection?) {
        checkout = "Main checkout \(ProjectFormat.tilde(repo.path))"
        branch = inspection?.status.health == .ok ? inspection?.status.branch : nil
    }
}
