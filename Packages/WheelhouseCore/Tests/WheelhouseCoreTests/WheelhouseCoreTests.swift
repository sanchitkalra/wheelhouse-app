import Testing
@testable import WheelhouseCore
@Test func priority() {
    #expect(SessionState.summary([.done, .working, .waiting, .error]) == .waiting)
    #expect(SessionState.summary([.idle, .done]) == .done)
    #expect(SessionState.summary([]) == .idle)
}
@Test func sampleShape() {
    let s = SidebarSnapshot.sample(now: 1_000_000)
    #expect(s.liveCount == 8 && s.needsYou.count == 4 && s.todos.count == 5)
}

import Testing
@testable import WheelhouseCore

@Test func sessionLifecycleHelpers() throws {
    let s = try WheelhouseStore(path: nil)
    try s.insert(Repo(id: "r", name: "r", path: "/r", createdAt: 1))
    try s.insert(Project(id: "p", repoId: "r", name: "p", createdAt: 1, lastActiveAt: 1))
    try s.insert(Session(id: "a", projectId: "p", title: "Session a", cwd: "/r", state: .working, startedAt: 2))
    try s.insert(Session(id: "b", projectId: "p", title: "Session b", cwd: "/r", startedAt: 3))
    #expect(try s.project(id: "p")?.name == "p" && s.repo(id: "r")?.path == "/r" && s.session(id: "zz") == nil)
    try s.markAllOpenSessionsDetached(at: 5)
    #expect(try s.session(id: "a")?.state == .idle)
    try s.setAgentSessionId(id: "a", "ag"); try s.setSessionTitle(id: "a", "hi")
    try s.endSession(id: "a", state: .error, at: 6)
    #expect(try s.openSessions(projectId: "p").map(\.id) == ["b"])
    let a = try #require(try s.session(id: "a"))
    #expect(a.endedAt == 6 && a.state == .error && a.agentSessionId == "ag" && a.title == "hi")
    try s.reopenSession(id: "a", at: 7)
    #expect(try s.openSessions(projectId: "p").map(\.id) == ["a", "b"])
    try s.recordEvent(sessionId: "a", kind: "working", payloadJSON: nil, at: 8)
    #expect(try s.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM session_events") } == 1)
}
