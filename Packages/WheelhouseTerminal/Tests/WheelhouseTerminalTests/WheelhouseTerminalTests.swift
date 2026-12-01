import Testing
@testable import WheelhouseTerminal
@Test func launchDefaults() { #expect(TerminalLaunch().env.isEmpty) }
@Test func themeConfigIsWheelhouseOwned() {
    let c = TerminalTheme(background: "#010203").configText
    #expect(c.contains("font-family = \"JetBrains Mono\"") && c.contains("font-size = 12.5") && c.contains("background = #010203"))
}

@Test func droppedPathsAreShellEscapedAndNeverRun() {
    #expect(DropText.text(forPaths: ["/tmp/a b.txt"]) == "/tmp/a\\ b.txt ")
    #expect(DropText.text(forPaths: ["/x/it's (1).png", "/y/z"]) == "/x/it\\'s\\ \\(1\\).png /y/z ")
    #expect(DropText.text(forPaths: ["/x/a\nrm -rf ~"]) == "/x/arm\\ -rf\\ \\~ ")   // control characters are dropped: no newline reaches the shell
    #expect(DropText.text(forPaths: ["/x/$(id)`y`;&|"]) == "/x/\\$\\(id\\)\\`y\\`\\;\\&\\| ")
    #expect(DropText.text(forPaths: []) == "")
    #expect(!DropText.text(forPaths: ["/a\n", "/b"]).contains("\n"))
}
