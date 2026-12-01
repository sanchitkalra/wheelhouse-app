import Foundation
import Observation

/// One pending approval as wheelhoused reported it. `command` is the RAW text (matched, echoed in `approve`); never render it directly.
public struct PendingApproval: Equatable, Identifiable, Sendable {
    public var id: String, sessionId: String, tool: String, command: String
    public var cwd: String?, expiresAt: Int
    public var shownAt: Date   // local receipt time (arming starts here)
    public init(id: String, sessionId: String, tool: String = "Bash", command: String, cwd: String? = nil, expiresAt: Int, shownAt: Date) {
        self.id = id; self.sessionId = sessionId; self.tool = tool; self.command = command; self.cwd = cwd
        self.expiresAt = expiresAt; self.shownAt = shownAt
    }
}

public enum ApprovalEvent: Sendable {
    case pending(PendingApproval)
    case resolved(id: String, allowed: Bool, reason: String?)
    case reset
}

/// Implemented by DaemonSupervisor (Apps/Wheelhouse); WheelhouseShell never imports WheelhouseIPC.
public protocol ApprovalSending: Sendable {
    func sendApprove(approvalId: String, command: String)
    func sendDismiss(approvalId: String)
}

public final class FakeApprovalSender: ApprovalSending, @unchecked Sendable {
    private let lock = NSLock()
    private var _approved: [(id: String, command: String)] = [], _dismissed: [String] = []
    public init() {}
    public var approved: [(id: String, command: String)] { lock.lock(); defer { lock.unlock() }; return _approved }
    public var dismissed: [String] { lock.lock(); defer { lock.unlock() }; return _dismissed }
    public func sendApprove(approvalId: String, command: String) { lock.lock(); _approved.append((approvalId, command)); lock.unlock() }
    public func sendDismiss(approvalId: String) { lock.lock(); _dismissed.append(approvalId); lock.unlock() }
}

public enum ApprovalControlState: Equatable, Sendable { case gone, arming, ready, expired }

/// The only approval state the UI reads. Pure bookkeeping: arming, expiry, resolve, reset; sends the exact raw command echo.
@MainActor @Observable
public final class ApprovalCenter {
    public static let armDelay: TimeInterval = 0.35
    public static let expiryMargin: TimeInterval = 0.5
    public private(set) var pending: [PendingApproval] = []   // expiresAt asc, then id
    public private(set) var timedOutSessions: Set<String> = []   // last approval of the session ended by timeout: bar says "Not approved in time"
    /// Floor for the arming clock: bumped whenever the bar (re)becomes visible to the user (pane selected, bar/sheet closed, session changed).
    public private(set) var armFloor = Date.distantPast
    @ObservationIgnored public var sender: (any ApprovalSending)?
    @ObservationIgnored private let clock: () -> Date

    public init(clock: @escaping () -> Date = Date.init) { self.clock = clock }

    public func apply(_ e: ApprovalEvent) {
        switch e {
        case .pending(var p):
            // The arming clock starts at receipt, stamped here on the main actor; a re-sent (snapshot) entry for a known id keeps its original clock.
            p.shownAt = pending.first(where: { $0.id == p.id })?.shownAt ?? clock()
            pending.removeAll { $0.id == p.id }
            timedOutSessions.remove(p.sessionId)
            pending.append(p)
            pending.sort { ($0.expiresAt, $0.id) < ($1.expiresAt, $1.id) }
        case .resolved(let id, _, let reason):
            if let p = pending.first(where: { $0.id == id }), reason == "timeout" { timedOutSessions.insert(p.sessionId) }
            pending.removeAll { $0.id == id }
        case .reset: pending.removeAll(); timedOutSessions.removeAll()
        }
    }

    public func pending(forSession id: String) -> PendingApproval? { pending.first { $0.sessionId == id } }
    public var now: Date { clock() }

    public func state(for id: String, now: Date) -> ApprovalControlState {
        pending.first(where: { $0.id == id }).map { Self.controlState(effective($0), now: now) } ?? .gone
    }
    /// `ready` = now >= shownAt + armDelay and now < expiresAt - 0.5.
    public static func controlState(_ p: PendingApproval, now: Date) -> ApprovalControlState {
        if now.timeIntervalSince1970 >= Double(p.expiresAt) - expiryMargin { return .expired }
        return now >= p.shownAt.addingTimeInterval(armDelay) ? .ready : .arming
    }
    public func state(for id: String) -> ApprovalControlState { state(for: id, now: clock()) }

    /// The user can see the approval again from now: it must be shown for `armDelay` before a key may approve it.
    public func rearm() { armFloor = clock() }
    /// `p` with its arming clock raised to the last `rearm()`; what the UI and `approve` judge.
    public func effective(_ p: PendingApproval) -> PendingApproval { var q = p; q.shownAt = max(p.shownAt, armFloor); return q }

    /// True only if the control is `ready`; sends the raw command exactly as wheelhoused reported it. The entry stays until wheelhoused answers `approvalResolved`.
    @discardableResult public func approve(id: String) -> Bool {
        guard state(for: id, now: clock()) == .ready, let p = pending.first(where: { $0.id == id }) else { return false }
        sender?.sendApprove(approvalId: p.id, command: p.command)
        return true
    }
    /// "Review": hands the decision to Claude's own prompt (wire `deny` -> fallthrough). Never discards anything.
    public func dismiss(id: String) {
        guard pending.contains(where: { $0.id == id }) else { return }
        sender?.sendDismiss(approvalId: id)
    }
}
