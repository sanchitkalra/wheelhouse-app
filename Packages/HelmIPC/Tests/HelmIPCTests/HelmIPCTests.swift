import Testing
@testable import HelmIPC
@Test func moduleLoads() { #expect(HelmIPCModule.name == "HelmIPC") }
