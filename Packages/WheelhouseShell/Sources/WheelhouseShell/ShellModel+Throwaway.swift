import Foundation
import WheelhouseCore
import WheelhouseAgents

public struct ThrowawayCheckout: Equatable, Sendable { public var repoID: String, path: String, status: WorktreeStatus
    public init(repoID: String, path: String, status: WorktreeStatus) { self.repoID = repoID; self.path = path; self.status = status } }
public struct MoveSessionRequest: Identifiable, Equatable, Sendable { public var id: String, title: String, repoName: String, repoPath: String   // id = session id
    public init(id: String, title: String, repoName: String, repoPath: String) { self.id = id; self.title = title; self.repoName = repoName; self.repoPath = repoPath } }

// docs/contracts/mt.md section 3. All TODO(B): stubs only.
extension ShellModel {
    public var throwawayContextRepo: Repo? { nil }          // TODO(B): shownProject?.repo
    public var pickerThrowawayRepoID: String? { nil }       // TODO(B)
    public func openThrowawayPicker(repoID: String? = nil) {}   // TODO(B)
    public func startThrowawaySession(repoID: String, agent: AgentID, mode: LaunchMode) {}   // TODO(B)
    public func loadThrowawayCheckout(repoID: String) {}    // TODO(B)
    public func requestMove(sessionID: String) {}           // TODO(B)
    public func move(sessionID: String, toProject: String) {}   // TODO(B)
}
