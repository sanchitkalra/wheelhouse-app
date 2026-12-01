import Foundation
import GRDB

/// `deny` = the user pressed Review/dismiss; `fallthrough` = timeout / expiry / disconnect / superseded.
public enum ApprovalDecisionRecord: String, Sendable { case allow, deny, `fallthrough` }
public struct PermissionRequestInfo: Equatable, Sendable {
    public var tool: String, command: String?, at: Int
    public init(tool: String, command: String?, at: Int) { self.tool = tool; self.command = command; self.at = at }
}

// docs/contracts/m5.md 1.2. Rules are exact + Bash only; glob rows are never read. Schema untouched.
extension WheelhouseStore {
    private static let ruleSelect = """
        SELECT r.id, r.tool, r.pattern, r.created_at,
          (SELECT MAX(p.resolved_at) FROM pending_approvals p WHERE p.decision = 'allow' AND p.tool = r.tool AND p.command = r.pattern) AS last_used,
          (SELECT COUNT(*) FROM pending_approvals p WHERE p.decision = 'allow' AND p.tool = r.tool AND p.command = r.pattern) AS uses
        FROM approval_rules r WHERE r.pattern_kind = 'exact'
        """
    private static func rule(_ r: Row) -> ApprovalRule {
        ApprovalRule(id: r["id"], tool: r["tool"], pattern: r["pattern"], createdAt: r["created_at"],
                     lastUsedAt: r["last_used"], useCount: r["uses"] ?? 0)
    }

    /// Exact rules, newest first, with derived lastUsedAt/useCount.
    public func approvalRules() throws -> [ApprovalRule] {
        try db.read { try Row.fetchAll($0, sql: Self.ruleSelect + " ORDER BY r.created_at DESC, r.id").map(Self.rule) }
    }
    /// wheelhoused's per-request read: same rows without the derived stats (cheap on a big approvals history).
    public func approvalRulesForMatching() throws -> [ApprovalRule] {
        try db.read {
            try Row.fetchAll($0, sql: "SELECT id, tool, pattern, created_at FROM approval_rules WHERE pattern_kind = 'exact'").map {
                ApprovalRule(id: $0["id"], tool: $0["tool"], pattern: $0["pattern"], createdAt: $0["created_at"])
            }
        }
    }

    /// Validates, INSERT OR IGNORE, returns the stored row (idempotent: an existing rule keeps its id).
    @discardableResult
    public func addApprovalRule(command: String, id: String, now: Int) throws -> ApprovalRule {
        if let e = ApprovalRules.validate(tool: "Bash", command: command) { throw e }
        return try db.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO approval_rules (id, tool, pattern_kind, pattern, created_at) VALUES (?, 'Bash', 'exact', ?, ?)",
                           arguments: [id, command, now])
            guard let r = try Row.fetchOne(db, sql: Self.ruleSelect + " AND r.tool = 'Bash' AND r.pattern = ?", arguments: [command]) else {
                throw DatabaseError(message: "approval rule not found after insert")
            }
            return Self.rule(r)
        }
    }

    public func removeApprovalRule(id: String) throws {
        try db.write { try $0.execute(sql: "DELETE FROM approval_rules WHERE id = ?", arguments: [id]) }
    }

    // MARK: wheelhoused side (single writer of pending_approvals)
    public func insertPendingApproval(id: String, sessionId: String, tool: String, command: String, cwd: String?, at: Int) throws {
        try db.write {
            try $0.execute(sql: "INSERT INTO pending_approvals (id, session_id, tool, command, cwd, created_at) VALUES (?, ?, ?, ?, ?, ?)",
                           arguments: [id, sessionId, tool, command, cwd, at])
        }
    }
    public func resolvePendingApproval(id: String, decision: ApprovalDecisionRecord, at: Int) throws {
        try db.write {
            try $0.execute(sql: "UPDATE pending_approvals SET resolved_at = ?, decision = ? WHERE id = ? AND resolved_at IS NULL",
                           arguments: [at, decision.rawValue, id])
        }
    }
    @discardableResult
    public func expireUnresolvedApprovals(at: Int) throws -> Int {
        try db.write {
            try $0.execute(sql: "UPDATE pending_approvals SET resolved_at = ?, decision = 'fallthrough' WHERE resolved_at IS NULL", arguments: [at])
            return $0.changesCount
        }
    }

    /// Bounded retention: deletes up to `limit` resolved rows resolved before `cutoff` (derived rule stats shrink with them).
    @discardableResult
    public func pruneResolvedApprovals(before cutoff: Int, limit: Int = 1000) throws -> Int {
        try db.write {
            try $0.execute(sql: "DELETE FROM pending_approvals WHERE id IN (SELECT id FROM pending_approvals WHERE resolved_at IS NOT NULL AND resolved_at < ? LIMIT ?)",
                           arguments: [cutoff, limit])
            return $0.changesCount
        }
    }

    // MARK: UI side
    /// The session's latest permission request while it is still waiting (from session_events, never from state_reason).
    /// A later working/turnFinished/sessionStarted/sessionEnded event means it was answered.
    public func latestPermissionRequest(sessionId: String) throws -> PermissionRequestInfo? {
        try db.read { db in
            guard try String.fetchOne(db, sql: "SELECT state FROM sessions WHERE id = ?", arguments: [sessionId]) == "waiting",
                  let row = try Row.fetchOne(db, sql: """
                    SELECT kind, ts, payload_json FROM session_events WHERE session_id = ?
                    AND kind IN ('needsPermission','working','turnFinished','sessionStarted','sessionEnded') ORDER BY id DESC LIMIT 1
                    """, arguments: [sessionId]),
                  (row["kind"] as String) == "needsPermission" else { return nil }
            let obj = (row["payload_json"] as String?).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            return PermissionRequestInfo(tool: obj?["tool"] as? String ?? "unknown", command: obj?["command"] as? String, at: row["ts"])
        }
    }
}
