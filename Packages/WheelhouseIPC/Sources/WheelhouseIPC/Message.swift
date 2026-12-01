import Foundation

public enum SessionState: String, Codable, Sendable, CaseIterable {
    case idle, done, working, error, waiting
    /// waiting > error > working > done > idle
    public var priority: Int {
        switch self { case .waiting: 4; case .error: 3; case .working: 2; case .done: 1; case .idle: 0 }
    }
    public static func aggregate(_ states: [SessionState]) -> SessionState {
        states.max { $0.priority < $1.priority } ?? .idle
    }
}

public enum MessageType: String, Codable, Sendable {
    case event, approvalRequest, approvalDecision, subscribe     // hook -> daemon (and reply)
    case stateChanged, approvalPending, approvalResolved          // daemon -> subscribers
    case approve, deny                                            // UI -> daemon
}

public enum Decision: String, Codable, Sendable { case allow, fallThrough = "fallthrough" }

/// One flat Codable struct per line; unused fields are omitted. See docs/contracts/ipc.md.
public struct Message: Codable, Sendable, Equatable {
    public var type: MessageType
    public var sessionId: String?
    public var payload: String?      // raw hook JSON (event, approvalRequest)
    public var tool: String?
    public var command: String?
    public var cwd: String?
    public var approvalId: String?
    public var decision: Decision?
    public var state: SessionState?
    public var reason: String?
    public var expiresAt: Int?       // unix seconds; approvalPending only

    public init(type: MessageType, sessionId: String? = nil, payload: String? = nil, tool: String? = nil,
                command: String? = nil, cwd: String? = nil, approvalId: String? = nil,
                decision: Decision? = nil, state: SessionState? = nil, reason: String? = nil, expiresAt: Int? = nil) {
        self.type = type; self.sessionId = sessionId; self.payload = payload; self.tool = tool
        self.command = command; self.cwd = cwd; self.approvalId = approvalId
        self.decision = decision; self.state = state; self.reason = reason; self.expiresAt = expiresAt
    }
}

public enum IPC {
    public static func socketPath(_ env: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let p = env["WHEELHOUSE_SOCKET"], !p.isEmpty { return p }
        return NSHomeDirectory() + "/Library/Application Support/Wheelhouse/wheelhoused.sock"
    }
}
