import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseAgents

// docs/contracts/m4b.md: AgentAdapter.launchCommand(... mode:, prompt:). Claude takes the prompt as trailing argv; others ignore it.

private func sess(_ agent: AgentID = .claude) -> Session { Session(id: "s", projectId: "p", agent: agent, title: "T", cwd: "/w", startedAt: 1) }
private let env = ["WHEELHOUSE_SESSION_ID": "s"]
private let claude = ClaudeCodeAdapter(environment: [:])

@Suite struct LaunchPromptTests {
    @Test func claudePromptIsTrailingArgv() {
        let l = claude.launchCommand(for: sess(), wheelhouseEnv: env, mode: .normal, prompt: "Fix the login bug")
        #expect(l.argv == ["claude", "Fix the login bug"])
        #expect(l.commandLine == "claude 'Fix the login bug'")
        #expect(l.cwd == "/w" && l.env == env)
    }
    @Test func promptComesAfterBypassFlagAndExtraArgs() {
        let c = ClaudeCodeAdapter(environment: ["WHEELHOUSE_CLAUDE_EXTRA_ARGS": "--settings /x.json"])
        let l = c.launchCommand(for: sess(), wheelhouseEnv: env, mode: .bypassPermissions, prompt: "go")
        #expect(l.argv == ["claude", "--dangerously-skip-permissions", "--settings", "/x.json", "go"])
    }
    @Test func dashLeadingPromptGetsDoubleDashGuard() {
        #expect(claude.launchCommand(for: sess(), wheelhouseEnv: env, mode: .normal, prompt: "--help me").argv == ["claude", "--", "--help me"])
        #expect(claude.launchCommand(for: sess(), wheelhouseEnv: env, mode: .normal, prompt: "- a bullet").argv == ["claude", "--", "- a bullet"])
        #expect(claude.launchCommand(for: sess(), wheelhouseEnv: env, mode: .normal, prompt: "a - b").argv == ["claude", "a - b"])   // only a LEADING dash
    }
    @Test func quotesInPromptSurviveShellQuoting() {
        let l = claude.launchCommand(for: sess(), wheelhouseEnv: env, mode: .normal, prompt: "don't $HOME \"x\"")
        #expect(l.argv.last == "don't $HOME \"x\"")
        #expect(l.commandLine == #"claude 'don'\''t $HOME "x"'"#)
    }
    @Test func blankOrNilPromptIsDropped() {
        for p in [nil, "", "   ", "\n\t "] as [String?] {
            #expect(claude.launchCommand(for: sess(), wheelhouseEnv: env, mode: .normal, prompt: p).argv == ["claude"])
        }
    }
    @Test func promptIsTrimmed() {
        #expect(claude.launchCommand(for: sess(), wheelhouseEnv: env, mode: .normal, prompt: "  hi \n").argv == ["claude", "hi"])
        #expect(claude.launchCommand(for: sess(), wheelhouseEnv: env, mode: .normal, prompt: "  -x ").argv == ["claude", "--", "-x"])
    }
    @Test func nilPromptMatchesTheOldEntryPoint() {
        #expect(claude.launchCommand(for: sess(), wheelhouseEnv: env, mode: .normal, prompt: nil) == claude.launchCommand(for: sess(), wheelhouseEnv: env, mode: .normal))
        #expect(claude.launchCommand(for: sess(), wheelhouseEnv: env, mode: .bypassPermissions, prompt: nil).argv == ["claude", "--dangerously-skip-permissions"])
    }
    /// Codex and Pi both open interactively with the prompt as a trailing argument (verified against `codex --help` / `pi --help`).
    @Test func codexAndPiTakeThePromptAsTrailingArgv() {
        let codex = LaunchOnlyAdapter.codex, pi = LaunchOnlyAdapter.pi
        #expect(codex.launchCommand(for: sess(.codex), wheelhouseEnv: env, mode: .normal, prompt: "do it").argv == ["codex", "do it"])
        #expect(codex.launchCommand(for: sess(.codex), wheelhouseEnv: env, mode: .bypassPermissions, prompt: "do it").argv
                == ["codex", "--dangerously-bypass-approvals-and-sandbox", "do it"])
        #expect(pi.launchCommand(for: sess(.pi), wheelhouseEnv: env, mode: .normal, prompt: "do it").argv == ["pi", "do it"])
        #expect(pi.launchCommand(for: sess(.pi), wheelhouseEnv: env, mode: .bypassPermissions, prompt: "do it").argv == ["pi", "do it"])   // no bypass flag exists
    }
    @Test func codexAndPiPromptEdgeCases() {
        for ad in [LaunchOnlyAdapter.codex, LaunchOnlyAdapter.pi] {
            #expect(ad.launchCommand(for: sess(ad.id), wheelhouseEnv: env, mode: .normal, prompt: "  ").argv == [ad.executable])      // blank: nothing appended
            #expect(ad.launchCommand(for: sess(ad.id), wheelhouseEnv: env, mode: .normal, prompt: nil).argv == [ad.executable])
            #expect(ad.launchCommand(for: sess(ad.id), wheelhouseEnv: env, mode: .normal, prompt: "-rf x").argv == [ad.executable, "--", "-rf x"])
        }
        #expect(LaunchOnlyAdapter.pi.launchCommand(for: sess(.pi), wheelhouseEnv: env, mode: .normal, prompt: "@notes.md fix").argv == ["pi", " @notes.md fix"])   // not read as a file
        #expect(LaunchOnlyAdapter.codex.launchCommand(for: sess(.codex), wheelhouseEnv: env, mode: .normal, prompt: "@x").argv == ["codex", "@x"])
    }
    @Test func resumeNeverCarriesAPrompt() {
        var s = sess(); s.agentSessionId = "abc"
        #expect(claude.resumeCommand(for: s, wheelhouseEnv: env)?.argv == ["claude", "--resume", "abc"])
    }
}
