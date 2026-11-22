import Testing
@testable import HelmTerminal
@Test func launchDefaults() { #expect(TerminalLaunch().env.isEmpty) }
