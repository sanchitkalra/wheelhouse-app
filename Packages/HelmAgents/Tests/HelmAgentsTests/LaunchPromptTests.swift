import Testing
import Foundation
import HelmCore
@testable import HelmAgents

// docs/contracts/m4b.md: AgentAdapter.launchCommand(... mode:, prompt:). Claude takes the prompt as trailing argv; others ignore it.

private func sess(_ agent: AgentID = .claude) -> Session { Session(id: "s", projectId: "p", agent: agent, title: "T", cwd: "/w", startedAt: 1) }
private let env = ["HELM_SESSION_ID": "s"]
private let claude = ClaudeCodeAdapter(environment: [:])

@Suite struct LaunchPromptTests {
    @Test func claudePromptIsTrailingArgv() {
        let l = claude.launchCommand(for: sess(), helmEnv: env, mode: .normal, prompt: "Fix the login bug")
        #expect(l.argv == ["claude", "Fix the login bug"])
        #expect(l.commandLine == "claude 'Fix the login bug'")
        #expect(l.cwd == "/w" && l.env == env)
    }
    @Test func promptComesAfterBypassFlagAndExtraArgs() {
        let c = ClaudeCodeAdapter(environment: ["HELM_CLAUDE_EXTRA_ARGS": "--settings /x.json"])
        let l = c.launchCommand(for: sess(), helmEnv: env, mode: .bypassPermissions, prompt: "go")
        #expect(l.argv == ["claude", "--dangerously-skip-permissions", "--settings", "/x.json", "go"])
    }
    @Test func dashLeadingPromptGetsDoubleDashGuard() {
        #expect(claude.launchCommand(for: sess(), helmEnv: env, mode: .normal, prompt: "--help me").argv == ["claude", "--", "--help me"])
        #expect(claude.launchCommand(for: sess(), helmEnv: env, mode: .normal, prompt: "- a bullet").argv == ["claude", "--", "- a bullet"])
        #expect(claude.launchCommand(for: sess(), helmEnv: env, mode: .normal, prompt: "a - b").argv == ["claude", "a - b"])   // only a LEADING dash
    }
    @Test func quotesInPromptSurviveShellQuoting() {
        let l = claude.launchCommand(for: sess(), helmEnv: env, mode: .normal, prompt: "don't $HOME \"x\"")
        #expect(l.argv.last == "don't $HOME \"x\"")
        #expect(l.commandLine == #"claude 'don'\''t $HOME "x"'"#)
    }
    @Test func blankOrNilPromptIsDropped() {
        for p in [nil, "", "   ", "\n\t "] as [String?] {
            #expect(claude.launchCommand(for: sess(), helmEnv: env, mode: .normal, prompt: p).argv == ["claude"])
        }
    }
    @Test func promptIsTrimmed() {
        #expect(claude.launchCommand(for: sess(), helmEnv: env, mode: .normal, prompt: "  hi \n").argv == ["claude", "hi"])
        #expect(claude.launchCommand(for: sess(), helmEnv: env, mode: .normal, prompt: "  -x ").argv == ["claude", "--", "-x"])
    }
    @Test func nilPromptMatchesTheOldEntryPoint() {
        #expect(claude.launchCommand(for: sess(), helmEnv: env, mode: .normal, prompt: nil) == claude.launchCommand(for: sess(), helmEnv: env, mode: .normal))
        #expect(claude.launchCommand(for: sess(), helmEnv: env, mode: .bypassPermissions, prompt: nil).argv == ["claude", "--dangerously-skip-permissions"])
    }
    @Test func otherAdaptersIgnoreThePrompt() {
        let a: [any AgentAdapter] = [LaunchOnlyAdapter.codex, LaunchOnlyAdapter.pi]
        for ad in a {
            for mode in [LaunchMode.normal, .bypassPermissions] {
                let with = ad.launchCommand(for: sess(ad.id), helmEnv: env, mode: mode, prompt: "do it")
                let without = ad.launchCommand(for: sess(ad.id), helmEnv: env, mode: mode)
                #expect(with == without && !with.argv.contains("do it"))
            }
        }
    }
    @Test func resumeNeverCarriesAPrompt() {
        var s = sess(); s.agentSessionId = "abc"
        #expect(claude.resumeCommand(for: s, helmEnv: env)?.argv == ["claude", "--resume", "abc"])
    }
}
