import Testing
@testable import HelmShell
@Test func moduleLoads() { #expect(HelmShellModule.name == "HelmShell") }
