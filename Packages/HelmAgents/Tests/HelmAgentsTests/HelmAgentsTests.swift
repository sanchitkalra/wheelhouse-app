import Testing
import Foundation
@testable import HelmAgents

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
    #expect(try parse("notification-idle") == .needsInput(reason: "Claude is waiting for your input"))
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
