import Foundation
import WheelhouseCore

/// Pure state of the "Move session to project" list: same-repo live projects, never a throwaway (contract section 5).
struct MoveSessionModel: Equatable {
    struct Target: Equatable, Identifiable { var id: String, name: String }
    let request: MoveSessionRequest
    let targets: [Target]
    var selection = 0

    init(request: MoveSessionRequest, snapshot: SidebarSnapshot) {
        self.request = request
        let group = snapshot.groups.first { $0.repo.path == request.repoPath || $0.repo.name == request.repoName }
        targets = (group?.live ?? []).filter { !$0.project.isThrowaway && $0.project.status == .live }.map { Target(id: $0.project.id, name: $0.project.name) }
    }
    var emptyText: String { "No other live projects in \(request.repoName). Create one with New project ⌘N." }
    var caveat: String { "Only the session moves. It keeps working in \(ProjectFormat.tilde(request.repoPath)); no files are moved." }
    mutating func step(_ d: Int) { guard !targets.isEmpty else { return }; selection = min(max(selection + d, 0), targets.count - 1) }
    var chosen: Target? { targets.indices.contains(selection) ? targets[selection] : nil }
}
