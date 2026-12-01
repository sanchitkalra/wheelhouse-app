import Testing
import Foundation
@testable import WheelhouseAgents

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}
private func parse(_ name: String) throws -> AgentEvent? { try ClaudeCodeAdapter().parse(event: fixture(name)) }

@Test func mappings() throws {
    #expect(try parse("session-start") == .sessionStarted(agentSessionID: "abc123"))
    #expect(try parse("user-prompt-submit") == .working)
    #expect(try parse("permission-request") == .needsPermission(tool: "Bash", command: "./gradlew test", cwd: "/work/proj"))
    #expect(try parse("permission-request-nocommand") == .needsPermission(tool: "Edit", command: nil, cwd: "/work/proj"))
    #expect(try parse("notification-permission") == .needsInput(reason: "Claude needs your permission"))
    #expect(try parse("notification-idle") == nil)  // idle_prompt: nothing is blocked on the user
    #expect(try parse("notification-other") == nil)
    #expect(try parse("stop") == .turnFinished)
    #expect(try parse("post-tool-use-edit") == .fileEdited(path: "/work/proj/a.swift"))
    #expect(try parse("post-tool-use-bash") == nil)
    #expect(try parse("session-end") == .sessionEnded(error: false))
    #expect(try parse("session-end-error") == .sessionEnded(error: true))
}

@Test func failSoft() throws {
    #expect(try parse("unknown-event") == nil)
    #expect(throws: AgentParseError.missingEventName) { try parse("no-event-name") }
    #expect(throws: AgentParseError.malformedJSON) { try ClaudeCodeAdapter().parse(event: Data("nope".utf8)) }
}

import WheelhouseCore
private let sess = Session(id: "s1", projectId: "p", title: "t", cwd: "/w", startedAt: 0)

@Test func launchResumeSnippet() throws {
    let a = ClaudeCodeAdapter(environment: ["WHEELHOUSE_CLAUDE_EXTRA_ARGS": "--settings /x/y.json"])
    let env = ["WHEELHOUSE_SESSION_ID": "s1"]
    #expect(a.launchCommand(for: sess, wheelhouseEnv: env) == LaunchSpec(argv: ["claude", "--settings", "/x/y.json"], env: env, cwd: "/w"))
    #expect(a.resumeCommand(for: sess, wheelhouseEnv: env) == nil)
    var r = sess; r.agentSessionId = "abc"
    #expect(a.resumeCommand(for: r, wheelhouseEnv: env)?.argv.prefix(3) == ["claude", "--resume", "abc"])
    let obj = try #require(JSONSerialization.jsonObject(with: Data(a.hookSnippet(wheelhouseHookPath: "/a b/wheelhouse-hook").utf8)) as? [String: Any])
    let hooks = try #require(obj["hooks"] as? [String: [[String: Any]]])
    #expect(hooks.count == 6)
    let h = try #require((hooks["PermissionRequest"]?[0]["hooks"] as? [[String: Any]])?[0])
    #expect(h["timeout"] as? Int == 40 && h["command"] as? String == "/a b/wheelhouse-hook")
}

@Test func registryAndQuoting() {
    #expect(AgentRegistry.adapter(for: .claude)?.id == .claude)
    #expect(AgentRegistry.adapter(for: .codex)?.id == .codex)   // launch-only adapter (no hooks yet)
    let f = FakeAgentAdapter(environment: ["WHEELHOUSE_FAKE_AGENT": "/t/fake-agent", "WHEELHOUSE_FAKE_SCRIPT": "/s/it's.jsonl"])
    #expect(f.launchCommand(for: sess, wheelhouseEnv: [:]).commandLine == "/t/fake-agent '/s/it'\\''s.jsonl'")
}

@Test func claudeTitleAndResumeComeFromTranscript() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let dir = home.appendingPathComponent("projects/-w-p")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let a: any AgentAdapter = ClaudeCodeAdapter(environment: ["WHEELHOUSE_CLAUDE_HOME": home.path])   // via the protocol, as the app calls it
    let s = Session(id: "h1", projectId: "p", title: "Claude Code 1", agentSessionId: "abc", cwd: "/w/p", startedAt: 0)
    #expect(!a.canResume(s) && a.sessionTitle(for: s) == nil)
    try """
    {"type":"user","message":"hi"}
    {"type":"ai-title","aiTitle":"Greeting","sessionId":"abc"}
    {"type":"custom-title","customTitle":"my-name","sessionId":"abc"}

    """.write(to: dir.appendingPathComponent("abc.jsonl"), atomically: true, encoding: .utf8)
    #expect(a.canResume(s) && a.sessionTitle(for: s) == "my-name")
}

@Test func bypassLaunchModesPerAgent() {
    let s = Session(id: "h", projectId: "p", title: "t", cwd: "/w", startedAt: 0)
    let claude: any AgentAdapter = ClaudeCodeAdapter(environment: [:])
    #expect(claude.supportsBypass)
    #expect(claude.launchCommand(for: s, wheelhouseEnv: [:], mode: .normal).argv == ["claude"])
    #expect(claude.launchCommand(for: s, wheelhouseEnv: [:], mode: .bypassPermissions).argv == ["claude", "--dangerously-skip-permissions"])
    let codex = AgentRegistry.adapter(for: .codex)!
    #expect(codex.supportsBypass)
    #expect(codex.launchCommand(for: s, wheelhouseEnv: [:], mode: .bypassPermissions).argv == ["codex", "--dangerously-bypass-approvals-and-sandbox"])
    let pi = AgentRegistry.adapter(for: .pi)!
    #expect(!pi.supportsBypass)
    #expect(pi.launchCommand(for: s, wheelhouseEnv: [:], mode: .bypassPermissions).argv == ["pi"])   // no bypass flag exists: never invented
}

@Test func detectFindsInstalledAgentsInGivenDirs() throws {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    for n in ["claude", "pi"] {
        let f = d.appendingPathComponent(n); try "#!/bin/sh\n".write(to: f, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
    }
    let found = AgentInstalls.detectSync(extraDirs: [d.path], shell: nil)
    #expect(found[.claude] == d.path + "/claude" && found[.pi] == d.path + "/pi" && found[.codex] == nil)
}
