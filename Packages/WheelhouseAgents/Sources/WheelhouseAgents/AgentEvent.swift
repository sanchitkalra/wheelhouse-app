/// Normalized agent event (WHEELHOUSE_PLAN.md §6.1).
public enum AgentEvent: Equatable, Sendable {
    case sessionStarted(agentSessionID: String?)
    case working
    case needsPermission(tool: String, command: String?, cwd: String?)
    case needsInput(reason: String?)
    case turnFinished
    case fileEdited(path: String)
    case sessionEnded(error: Bool)
}
