import WheelhouseCore
import WheelhouseDaemon

/// Allowlist = `approval_rules` (exact, Bash), read fresh on EVERY request so a revoke is effective at once.
/// Any throw means "cannot tell" and the daemon falls through (I2). The daemon bounds the call to 1 s.
struct StoreRuleSource: ApprovalPolicy {
    let store: WheelhouseStore
    func isAllowlisted(tool: String, command: String) throws -> Bool {
        ApprovalRules.match(try store.approvalRulesForMatching(), tool: tool, command: command) != nil
    }
}
