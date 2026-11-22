import Foundation
import HelmCore

public struct LaunchSpec: Sendable, Equatable {
    public var argv: [String], env: [String: String], cwd: String
    public init(argv: [String], env: [String: String] = [:], cwd: String) { self.argv = argv; self.env = env; self.cwd = cwd }
    /// argv shell-quoted (single quotes) for TerminalLaunch.command.
    public var commandLine: String {
        argv.map { a in
            a.range(of: #"^[A-Za-z0-9_@%+=:,./-]+$"#, options: .regularExpression) != nil
                ? a : "'" + a.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }.joined(separator: " ")
    }
}

/// How a new session starts. `bypassPermissions` skips the agent's own permission prompts (the agent's "dangerous" flag).
public enum LaunchMode: String, Sendable, Equatable { case normal, bypassPermissions }

public protocol AgentAdapter: Sendable {
    var id: AgentID { get }
    var displayName: String { get }
    func launchCommand(for s: Session, helmEnv: [String: String]) -> LaunchSpec
    /// Whether this agent has a bypass-permissions start (e.g. Claude `--dangerously-skip-permissions`).
    var supportsBypass: Bool { get }
    func launchCommand(for s: Session, helmEnv: [String: String], mode: LaunchMode) -> LaunchSpec
    /// `prompt` is the session's first input where the agent accepts one as an argument; adapters that cannot ignore it.
    func launchCommand(for s: Session, helmEnv: [String: String], mode: LaunchMode, prompt: String?) -> LaunchSpec
    func resumeCommand(for s: Session, helmEnv: [String: String]) -> LaunchSpec?
    /// JSON text for the user to paste; Helm never installs it.
    func hookSnippet(helmHookPath: String) -> String
    func parse(event: Data) throws -> AgentEvent?
    /// Whether `resumeCommand` can actually restore the conversation (e.g. a transcript exists).
    func canResume(_ s: Session) -> Bool
    /// The agent's own name for the session (e.g. from `/rename`), if it keeps one.
    func sessionTitle(for s: Session) -> String?
}

public extension AgentAdapter {
    /// Defaults (these are protocol requirements, so conformers' own versions win through `any AgentAdapter`).
    func canResume(_ s: Session) -> Bool { true }
    func sessionTitle(for s: Session) -> String? { nil }
    var supportsBypass: Bool { false }
    func launchCommand(for s: Session, helmEnv: [String: String], mode: LaunchMode) -> LaunchSpec { launchCommand(for: s, helmEnv: helmEnv) }
    func launchCommand(for s: Session, helmEnv: [String: String], mode: LaunchMode, prompt: String?) -> LaunchSpec {
        launchCommand(for: s, helmEnv: helmEnv, mode: mode)
    }
}

public enum AgentRegistry {
    public static func adapter(for id: AgentID) -> AgentAdapter? {
        switch id {
        case .claude: ClaudeCodeAdapter()
        case .other: FakeAgentAdapter()
        case .codex: LaunchOnlyAdapter.codex
        case .pi: LaunchOnlyAdapter.pi
        }
    }
}

/// Test/dev agent (Tools/fake-agent). Binary from HELM_FAKE_AGENT, else `fake-agent` next to the app's helpers;
/// optional script from HELM_FAKE_SCRIPT. Reuses Claude hook parsing since fake-agent emits Claude-shaped JSON.
public struct FakeAgentAdapter: AgentAdapter {
    public let id = AgentID.other
    public let displayName = "Fake Agent"
    private let environment: [String: String]
    public init(environment: [String: String] = ProcessInfo.processInfo.environment) { self.environment = environment }

    private var path: String {
        if let p = environment["HELM_FAKE_AGENT"], !p.isEmpty { return p }
        let dir = Bundle.main.executableURL?.deletingLastPathComponent().path ?? "."
        return dir + "/fake-agent"
    }
    private func spec(_ s: Session, _ env: [String: String]) -> LaunchSpec {
        LaunchSpec(argv: [path] + (environment["HELM_FAKE_SCRIPT"].map { [$0] } ?? []), env: env, cwd: s.cwd)
    }
    public func launchCommand(for s: Session, helmEnv: [String: String]) -> LaunchSpec { spec(s, helmEnv) }
    public func resumeCommand(for s: Session, helmEnv: [String: String]) -> LaunchSpec? { nil }
    public func hookSnippet(helmHookPath: String) -> String { ClaudeCodeAdapter().hookSnippet(helmHookPath: helmHookPath) }
    public func parse(event: Data) throws -> AgentEvent? { try ClaudeCodeAdapter().parse(event: event) }
}
