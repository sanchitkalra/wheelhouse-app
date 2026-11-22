import Foundation
import HelmCore

public enum AgentParseError: Error, Equatable { case malformedJSON, missingEventName }

/// Maps Claude Code hook stdin JSON to AgentEvent (HELM_PLAN.md §6.2).
public struct ClaudeCodeAdapter: AgentAdapter {
    public let id = AgentID.claude
    public let displayName = "Claude Code"
    private let environment: [String: String]
    public init(environment: [String: String] = ProcessInfo.processInfo.environment) { self.environment = environment }

    private var extraArgs: [String] {
        (environment["HELM_CLAUDE_EXTRA_ARGS"] ?? "").split(separator: " ").map(String.init)
    }
    public func launchCommand(for s: Session, helmEnv: [String: String]) -> LaunchSpec {
        LaunchSpec(argv: ["claude"] + extraArgs, env: helmEnv, cwd: s.cwd)
    }
    public func resumeCommand(for s: Session, helmEnv: [String: String]) -> LaunchSpec? {
        guard let a = s.agentSessionId, !a.isEmpty else { return nil }
        return LaunchSpec(argv: ["claude", "--resume", a] + extraArgs, env: helmEnv, cwd: s.cwd)
    }
    public func hookSnippet(helmHookPath: String) -> String {
        func entry(_ name: String, timeout: Int? = nil) -> String {
            let t = timeout.map { ", \"timeout\": \($0)" } ?? ""
            return "    \"\(name)\": [{ \"hooks\": [{ \"type\": \"command\", \"command\": \(json(helmHookPath))\(t) }] }]"
        }
        let names = ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Notification", "Stop", "SessionEnd"]
        return "{\n  \"hooks\": {\n" + names.map { entry($0, timeout: $0 == "PermissionRequest" ? 40 : nil) }.joined(separator: ",\n") + "\n  }\n}\n"
    }
    private func json(_ s: String) -> String {
        (try? JSONSerialization.data(withJSONObject: [s], options: [.withoutEscapingSlashes]))
            .flatMap { String(data: $0, encoding: .utf8) }.map { String($0.dropFirst().dropLast()) } ?? "\"\""
    }

    /// nil = known-irrelevant or unknown event (fail soft). Throws only on unparseable input.
    public func parse(event: Data) throws -> AgentEvent? {
        guard let obj = try? JSONSerialization.jsonObject(with: event) as? [String: Any] else {
            throw AgentParseError.malformedJSON
        }
        guard let name = obj["hook_event_name"] as? String else { throw AgentParseError.missingEventName }
        let input = obj["tool_input"] as? [String: Any]
        switch name {
        case "SessionStart": return .sessionStarted(agentSessionID: obj["session_id"] as? String)
        case "UserPromptSubmit": return .working
        case "PermissionRequest":
            return .needsPermission(tool: obj["tool_name"] as? String ?? "unknown",
                                    command: input?["command"] as? String,
                                    cwd: obj["cwd"] as? String)
        case "Notification":
            let message = obj["message"] as? String
            switch obj["notification_type"] as? String {
            case "permission_prompt", "idle_prompt", "elicitation_dialog": return .needsInput(reason: message)
            case nil: return message == nil ? nil : .needsInput(reason: message) // older payloads
            default: return nil // e.g. auth_success
            }
        case "Stop": return .turnFinished
        case "PostToolUse":
            guard let path = input?["file_path"] as? String else { return nil }
            return .fileEdited(path: path)
        // ponytail: "error" is a guess; real failures likely come from the PTY exit code (open question).
        case "SessionEnd": return .sessionEnded(error: (obj["reason"] as? String) == "error")
        default: return nil
        }
    }
}
