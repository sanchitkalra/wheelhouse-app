import Foundation
import WheelhouseCore

/// One waiting session as the sidebar strip and the command bar show it (one list, so copy and order cannot drift).
public struct NeedsYouRow: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable { case approvable(PendingApproval), permission(PermissionRequestInfo?), asked }
    public var id: String               // session id
    public var projectId: String, projectName: String
    public var sessionTitle: String?
    public var kind: Kind
    public var reasonText: String
    public var since: Int
    public var isApprovable: Bool { if case .approvable = kind { true } else { false } }
    public var pending: PendingApproval? { if case .approvable(let p) = kind { p } else { nil } }
    /// The strip's item type with `reason` replaced by `reasonText`.
    public var stripItem: SidebarSnapshot.NeedsYouItem { .init(id: id, projectId: projectId, projectName: projectName, reason: reasonText, since: since) }
}

public enum NeedsYouRows {
    /// Approvable rows first by `expiresAt` asc, then the rest by `since` desc. Commands are shown sanitised and on one line.
    public static func build(items: [SidebarSnapshot.NeedsYouItem], pending: [PendingApproval], requests: [String: PermissionRequestInfo],
                             titles: [String: String]) -> [NeedsYouRow] {
        let rows: [NeedsYouRow] = items.map { it in
            let title = titles[it.id]
            func row(_ kind: NeedsYouRow.Kind, _ text: String) -> NeedsYouRow {
                NeedsYouRow(id: it.id, projectId: it.projectId, projectName: it.projectName, sessionTitle: title, kind: kind, reasonText: text, since: it.since)
            }
            if let p = pending.first(where: { $0.sessionId == it.id }) {
                return row(.approvable(p), "Can approve · " + oneLine(p.command))
            }
            if it.reason.hasPrefix("Asked") { return row(.asked, it.reason) }
            let req = requests[it.id]
            if let c = req?.command { return row(.permission(req), "Permission · " + oneLine(c)) }
            return row(.permission(req), oneLine(it.reason))   // state_reason may carry a raw command: sanitise it too
        }
        return rows.filter(\.isApprovable).sorted { ($0.pending?.expiresAt ?? 0, $0.id) < ($1.pending?.expiresAt ?? 0, $1.id) }
            + rows.filter { !$0.isApprovable }.sorted { ($1.since, $0.id) < ($0.since, $1.id) }
    }
    static func oneLine(_ raw: String) -> String { CommandDisplay.sanitize(raw, flavour: .review).oneLine }
}

extension ShellModel {
    public var needsYouRows: [NeedsYouRow] {
        NeedsYouRows.build(items: snapshot.needsYou, pending: approvals.pending, requests: permissionRequests,
                           titles: (manager?.sessions ?? [:]).mapValues(\.title))
    }
}
