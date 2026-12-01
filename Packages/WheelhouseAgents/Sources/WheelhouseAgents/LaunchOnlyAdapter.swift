import Foundation
import WheelhouseCore

/// An agent Wheelhouse can start in a project and show a terminal for, but that has no hook integration yet: its state stays "idle"
/// (no live working/waiting), it cannot be resumed by id, and nothing is parsed. Real adapters replace these per agent.
public struct LaunchOnlyAdapter: AgentAdapter {
    public let id: AgentID
    public let displayName: String
    let executable: String
    let bypassArgs: [String]
    public var supportsBypass: Bool { !bypassArgs.isEmpty }

    /// Codex: `--dangerously-bypass-approvals-and-sandbox` skips approvals AND the sandbox.
    public static let codex = LaunchOnlyAdapter(id: .codex, displayName: "Codex", executable: "codex",
                                                bypassArgs: ["--dangerously-bypass-approvals-and-sandbox"])
    /// Pi runs its tools directly (no permission prompts), so there is no bypass mode.
    public static let pi = LaunchOnlyAdapter(id: .pi, displayName: "Pi", executable: "pi", bypassArgs: [])

    public func launchCommand(for s: Session, wheelhouseEnv: [String: String]) -> LaunchSpec { launchCommand(for: s, wheelhouseEnv: wheelhouseEnv, mode: .normal) }
    public func launchCommand(for s: Session, wheelhouseEnv: [String: String], mode: LaunchMode) -> LaunchSpec {
        launchCommand(for: s, wheelhouseEnv: wheelhouseEnv, mode: mode, prompt: nil)
    }
    /// Codex (`codex [OPTIONS] [PROMPT]`) and Pi (`pi [options] [--] [messages…]`) both open interactively with the
    /// prompt as a trailing argument; `--` first when it starts with a dash. Pi also reads a leading "@" as a file, so
    /// such a prompt gets a leading space to stay plain text.
    public func launchCommand(for s: Session, wheelhouseEnv: [String: String], mode: LaunchMode, prompt: String?) -> LaunchSpec {
        var t = prompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if id == .pi, t.hasPrefix("@") { t = " " + t }
        let tail = t.isEmpty ? [] : (t.hasPrefix("-") ? ["--", t] : [t])
        return LaunchSpec(argv: [executable] + (mode == .bypassPermissions ? bypassArgs : []) + tail, env: wheelhouseEnv, cwd: s.cwd)
    }
    public func resumeCommand(for s: Session, wheelhouseEnv: [String: String]) -> LaunchSpec? { nil }   // no session id without hooks: fresh start
    public func hookSnippet(wheelhouseHookPath: String) -> String { "" }
    public func parse(event: Data) throws -> AgentEvent? { nil }
}
