import Testing
@testable import HelmTerminal
@Test func moduleLoads() { #expect(HelmTerminalModule.name == "HelmTerminal") }
