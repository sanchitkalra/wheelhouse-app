import Testing
@testable import HelmAgents
@Test func moduleLoads() { #expect(HelmAgentsModule.name == "HelmAgents") }
