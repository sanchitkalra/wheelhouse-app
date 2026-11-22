import Testing
@testable import HelmTerminal
@Test func launchDefaults() { #expect(TerminalLaunch().env.isEmpty) }
@Test func themeConfigIsHelmOwned() {
    let c = TerminalTheme(background: "#010203").configText
    #expect(c.contains("font-family = \"JetBrains Mono\"") && c.contains("font-size = 12.5") && c.contains("background = #010203"))
}
