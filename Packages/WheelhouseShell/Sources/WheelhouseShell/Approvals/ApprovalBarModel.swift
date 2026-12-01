import Foundation
import WheelhouseCore

/// What the pane bar shows for one session: pure, so mode selection (I1/I4) and copy are unit-testable.
public struct ApprovalBarContent: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        case approve(PendingApproval)          // the ONLY mode that has an Approve control
        case review(command: String?, timedOut: Bool)
    }
    public var mode: Mode
    public var sessionId: String
    public var cwd: String?

    /// nil = no bar. `pending` shows approve mode until its local expiry; a waiting Bash request with a command shows review mode.
    public static func make(sessionId: String, running: Bool, waiting: Bool, pending: PendingApproval?, request: PermissionRequestInfo?,
                            timedOut: Bool, now: Date) -> ApprovalBarContent? {
        guard running else { return nil }
        if let p = pending {
            if now.timeIntervalSince1970 < Double(p.expiresAt) { return .init(mode: .approve(p), sessionId: sessionId, cwd: p.cwd) }
            return .init(mode: .review(command: p.command, timedOut: true), sessionId: sessionId, cwd: p.cwd)   // wheelhoused's push is late: the native prompt is up
        }
        guard waiting, let r = request, r.tool == "Bash", let c = r.command else { return nil }
        return .init(mode: .review(command: c, timedOut: timedOut), sessionId: sessionId, cwd: nil)
    }

    public var approvable: PendingApproval? { if case .approve(let p) = mode { p } else { nil } }
    public var rawCommand: String? {
        switch mode { case .approve(let p): p.command; case .review(let c, _): c }
    }
    public var title: String {
        switch mode {
        case .approve: "Allowlisted command"
        case .review(_, let t): t ? "Not approved in time" : "Permission needed"
        }
    }
    /// "Asks in terminal in 24s"
    public static func countdown(expiresAt: Int, now: Date) -> String {
        "Asks in terminal in \(max(0, Int((Double(expiresAt) - now.timeIntervalSince1970).rounded(.up))))s"
    }
    public var canAlwaysAllow: Bool { if case .review(let c?, _) = mode { ApprovalRules.validate(tool: "Bash", command: c) == nil } else { false } }
    public func announcement(sessionTitle: String) -> String {
        guard let p = approvable else { return "Permission needed in \(sessionTitle)" }
        return "Approval needed in \(sessionTitle): \(CommandDisplay.sanitize(p.command, flavour: .approve).oneLine). Option command return approves."
    }
}
