import Foundation

public protocol ApprovalPolicy: Sendable {
    /// Throwing = "cannot tell": the daemon treats it as false (I2).
    func isAllowlisted(tool: String, command: String) throws -> Bool
}

/// Never allowlisted (no rules source configured).
struct NeverAllowlisted: ApprovalPolicy {
    func isAllowlisted(tool: String, command: String) throws -> Bool { false }
}

/// Byte-exact membership: one command per line, no trimming, no globs, never prefix (I8). Swift `==` is not used.
public func isAllowlisted(_ command: String, allowlist: String) -> Bool {
    let c = Array(command.utf8)
    return !c.isEmpty && allowlist.utf8.split(separator: 10, omittingEmptySubsequences: true).contains { $0.elementsEqual(c) }
}

/// Legacy WHEELHOUSE_ALLOWLIST file, re-read per request. Memory-only mode and tests only; wheelhoused ignores it when WHEELHOUSE_DB is set.
public struct FileAllowlistPolicy: ApprovalPolicy {
    let path: String
    public init(path: String) { self.path = path }
    public func isAllowlisted(tool: String, command: String) throws -> Bool {
        guard tool.utf8.elementsEqual("Bash".utf8) else { return false }
        return WheelhouseDaemon.isAllowlisted(command, allowlist: (try? String(contentsOfFile: path, encoding: .utf8)) ?? "")
    }
}
