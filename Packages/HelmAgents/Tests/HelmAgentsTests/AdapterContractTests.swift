import Testing
import Foundation
import HelmCore
@testable import HelmAgents

// Acceptance tests derived from docs/contracts/m3.md ("HelmAgents") and HELM_PLAN.md §6. No real agent, no network.

private func session(agentSessionId: String? = nil, cwd: String = "/work/proj") -> Session {
    Session(id: "sess-1", projectId: "p1", agent: .claude, title: "Claude Code", agentSessionId: agentSessionId, cwd: cwd, startedAt: 1)
}
private let helmEnv = ["HELM_SESSION_ID": "sess-1", "HELM_SOCKET": "/tmp/h.sock"]

/// Process-env mutation is global: every test that touches it lives in this serialized suite.
private func withEnv<T>(_ k: String, _ v: String?, _ body: () throws -> T) rethrows -> T {
    let old = ProcessInfo.processInfo.environment[k]
    if let v { setenv(k, v, 1) } else { unsetenv(k) }
    defer { if let old { setenv(k, old, 1) } else { unsetenv(k) } }
    return try body()
}

@Suite(.serialized) struct AdapterContractTests {
    let claude = ClaudeCodeAdapter()

    // MARK: launch / resume

    @Test func launchBasics() {
        withEnv("HELM_CLAUDE_EXTRA_ARGS", nil) {
            let l = ClaudeCodeAdapter().launchCommand(for: session(cwd: "/work/my proj"), helmEnv: helmEnv)
            #expect(l.argv == ["claude"])
            #expect(l.cwd == "/work/my proj")
            #expect(l.env["HELM_SESSION_ID"] == "sess-1")
            #expect(l.env["HELM_SOCKET"] == "/tmp/h.sock")
            #expect(l.env["HELM_DB"] == nil, "HELM_DB must not be passed to agents")
        }
    }

    @Test func launchEnvKeepsEveryHelmEnvEntry() {
        let l = claude.launchCommand(for: session(), helmEnv: helmEnv.merging(["X_CUSTOM": "1"]) { $1 })
        for (k, v) in helmEnv.merging(["X_CUSTOM": "1"], uniquingKeysWith: { $1 }) { #expect(l.env[k] == v) }
    }

    @Test func extraArgsFromProcessEnvAreSpaceSplitAndAppended() {
        // adapter snapshots the process environment at init
        withEnv("HELM_CLAUDE_EXTRA_ARGS", "--settings /tmp/x.json") {
            #expect(ClaudeCodeAdapter().launchCommand(for: session(), helmEnv: helmEnv).argv == ["claude", "--settings", "/tmp/x.json"])
        }
        #expect(ClaudeCodeAdapter(environment: ["HELM_CLAUDE_EXTRA_ARGS": "-a -b"]).launchCommand(for: session(), helmEnv: helmEnv).argv == ["claude", "-a", "-b"])
    }

    @Test func emptyExtraArgsAddNothing() {
        withEnv("HELM_CLAUDE_EXTRA_ARGS", "") {
            #expect(ClaudeCodeAdapter().launchCommand(for: session(), helmEnv: helmEnv).argv == ["claude"])
        }
    }

    @Test func resumeNilWithoutAgentSessionId() {
        #expect(claude.resumeCommand(for: session(agentSessionId: nil), helmEnv: helmEnv) == nil)
    }

    @Test func resumeUsesAgentSessionId() throws {
        try withEnv("HELM_CLAUDE_EXTRA_ARGS", nil) {
            let r = try #require(ClaudeCodeAdapter().resumeCommand(for: session(agentSessionId: "abc-123", cwd: "/w"), helmEnv: helmEnv))
            #expect(r.argv == ["claude", "--resume", "abc-123"])
            #expect(r.cwd == "/w")
            #expect(r.env["HELM_SESSION_ID"] == "sess-1")
            #expect(r.env["HELM_SOCKET"] == "/tmp/h.sock")
        }
    }

    // MARK: hook snippet

    private func snippet(_ path: String) throws -> [String: Any] {
        let obj = try JSONSerialization.jsonObject(with: Data(claude.hookSnippet(helmHookPath: path).utf8))
        return try #require(obj as? [String: Any])
    }

    @Test func snippetHasExactlySixEventsWithCommand() throws {
        let path = "/Applications/Helm.app/Contents/Helpers/helm-hook"
        let hooks = try #require(try snippet(path)["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Notification", "Stop", "SessionEnd"])
        for (name, v) in hooks {
            let groups = try #require(v as? [[String: Any]], "\(name)")
            #expect(groups.count == 1)
            let inner = try #require(groups[0]["hooks"] as? [[String: Any]])
            #expect(inner.count == 1)
            #expect(inner[0]["type"] as? String == "command")
            #expect(inner[0]["command"] as? String == path)
        }
    }

    @Test func snippetTimeout40OnlyOnPermissionRequest() throws {
        let hooks = try #require(try snippet("/x/helm-hook")["hooks"] as? [String: [[String: Any]]])
        for (name, groups) in hooks {
            let t = (groups[0]["hooks"] as? [[String: Any]])?[0]["timeout"] as? Int
            if name == "PermissionRequest" { #expect(t == 40) } else { #expect(t != 40, "\(name)") }
        }
    }

    @Test func snippetPathWithSpacesAndQuotesRoundTripsThroughJSON() throws {
        let path = "/Users/a b/Helm \"x\".app/Contents/Helpers/helm-hook"
        let hooks = try #require(try snippet(path)["hooks"] as? [String: [[String: Any]]])
        for (_, g) in hooks { #expect((g[0]["hooks"] as? [[String: Any]])?[0]["command"] as? String == path) }
    }

    // MARK: registry

    @Test func registryClaude() throws {
        let a = try #require(AgentRegistry.adapter(for: .claude))
        #expect(a.id == .claude)
        #expect(a.displayName == "Claude Code")
    }

    @Test func codexAndPiAreLaunchOnlyAdapters() throws {   // started and shown, but no hooks yet: nothing parsed, no resume
        for id in [AgentID.codex, .pi] {
            let a = try #require(AgentRegistry.adapter(for: id))
            #expect(a.id == id && a.hookSnippet(helmHookPath: "/x").isEmpty)
            #expect(try a.parse(event: Data("{}".utf8)) == nil)
        }
    }

    @Test func registryOtherLaunchesFakeAgentFromEnv() throws {
        try withEnv("HELM_FAKE_AGENT", "/opt/fake agent/fake-agent") {
            let a = try #require(AgentRegistry.adapter(for: .other))
            #expect(a.id == .other)
            let l = a.launchCommand(for: Session(id: "s", projectId: "p", agent: .other, title: "t", cwd: "/w", startedAt: 1), helmEnv: helmEnv)
            #expect(l.argv.first == "/opt/fake agent/fake-agent")
            #expect(l.cwd == "/w")
            #expect(l.env["HELM_SESSION_ID"] == "sess-1")
        }
    }

    // MARK: commandLine quoting (executed by a real shell)

    private func run(_ spec: LaunchSpec) throws -> String {
        let p = Process(), o = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", spec.commandLine]
        p.standardOutput = o; p.standardError = FileHandle.nullDevice
        try p.run()
        let out = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return String(decoding: out, as: UTF8.self)
    }

    @Test func commandLineRoundTripsHostileArguments() throws {
        let args = ["a b", "it's", "say \"hi\"", "$HOME", "`echo pwned`", "x;echo pwned", "back\\slash", "", "*", "tab\there", "uni é"]
        let spec = LaunchSpec(argv: ["/usr/bin/printf", "[%s]\n"] + args, env: [:], cwd: "/")
        #expect(try run(spec) == args.map { "[\($0)]\n" }.joined())
    }

    @Test func commandLineQuotesExecutablePathWithSpacesAndQuotes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("h q'\"-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("my agent")
        try "#!/bin/sh\necho \"ran $1\"\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        #expect(try run(LaunchSpec(argv: [script.path, "x y"], env: [:], cwd: "/")) == "ran x y\n")
    }

    @Test func commandLineForPlainArgvIsReadable() {
        let l = LaunchSpec(argv: ["claude", "--resume", "abc-123"], env: [:], cwd: "/")
        #expect(l.commandLine.contains("--resume"))
        #expect(l.commandLine.contains("abc-123"))
    }
}
