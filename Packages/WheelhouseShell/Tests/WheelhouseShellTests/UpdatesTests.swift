import Testing
@testable import WheelhouseShell

@MainActor
struct UpdatesTests {
    @Test func warningOnlyWhenAgentsRun() {
        #expect(UpdateWarning.message(running: 0) == nil)
        #expect(UpdateWarning.message(running: 1)?.hasPrefix("1 agent is running.") == true)
        #expect(UpdateWarning.message(running: 3)?.hasPrefix("3 agents are running.") == true)
        #expect(UpdateWarning.later == "Later" && UpdateWarning.installAnyway == "Install anyway")
    }
    @Test func modelHasNoUpdateByDefault() {
        let m = ShellModel()
        #expect(m.updater == nil && !m.updateAvailable && m.runningAgentCount == 0)
    }
}
