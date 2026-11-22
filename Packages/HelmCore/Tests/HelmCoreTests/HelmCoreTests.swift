import Testing
@testable import HelmCore
@Test func priority() {
    #expect(SessionState.summary([.done, .working, .waiting, .error]) == .waiting)
    #expect(SessionState.summary([.idle, .done]) == .done)
    #expect(SessionState.summary([]) == .idle)
}
@Test func sampleShape() {
    let s = SidebarSnapshot.sample(now: 1_000_000)
    #expect(s.liveCount == 8 && s.needsYou.count == 4 && s.todos.count == 5)
}
