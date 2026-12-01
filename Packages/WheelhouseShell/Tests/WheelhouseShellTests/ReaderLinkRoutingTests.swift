import Testing
import Foundation
import WheelhouseCore
import WheelhouseReader
import WheelhouseTerminal
@testable import WheelhouseShell

// docs/contracts/m6.md 2.2 (`LinkRoutingTests`): terminalDidActivateLink -> LinkResolver -> URLOpening / reader.open + reveal.
@MainActor @Suite struct ReaderLinkRoutingTests {
    @Test func relativePathResolvesAgainstTheSessionCwdOfThatTerminal() throws {
        let r = try ReaderRig(); let s = try r.session()
        let p = r.addFile("src/Foo.swift")
        r.link("src/Foo.swift", in: s)
        #expect(r.reader().tabs.map(\.path) == [p])
        #expect(r.reader().tabs.first?.pendingLine == nil)
        #expect(r.grants.isGranted(p))
    }
    @Test func lineAndColumnLandInPendingLine() throws {
        let r = try ReaderRig(); let s = try r.session()
        _ = r.addFile("src/Foo.swift")
        r.link("src/Foo.swift:42:7", in: s)
        #expect(r.reader().tabs.first?.pendingLine == 42)
        r.link("(src/Foo.swift:9).", in: s)
        #expect(r.reader().tabs.count == 1 && r.reader().tabs.first?.pendingLine == 9, "same tab, new line, trailing punctuation stripped")
    }
    @Test func cwdOfAnotherSessionOfAnotherProject() throws {
        let r = try ReaderRig()
        let s1 = try r.session()
        let rel = "only-in-p1.md"
        let p = r.addFile(rel)
        r.link(rel, in: s1)
        #expect(r.reader("p1").tabs.map(\.path) == [p] && r.reader("p2").tabs.isEmpty && r.reader("p3").tabs.isEmpty, "per-project readers")
        #expect(r.model.readerModel(forProject: "p1") === r.reader("p1") && r.reader("p1") !== r.reader("p2"))
    }
    @Test func dockShellUsesTheDockCwd() throws {
        let r = try ReaderRig(); _ = try r.session()
        let p = r.addFile("docs/PLAN.md")
        r.link("docs/PLAN.md", in: "dock:p1:1")
        #expect(r.reader().tabs.map(\.path) == [p], "the dock's start cwd is the session's working directory (the worktree)")
    }
    @Test func absolutePathAndTildeAreNotRelative() throws {
        let r = try ReaderRig(); let s = try r.session()
        r.probe.files["/etc/elsewhere/a.md"] = .regular; r.loader.texts["/etc/elsewhere/a.md"] = "x"
        r.link("/etc/elsewhere/a.md", in: s)
        #expect(r.reader().tabs.map(\.path) == ["/etc/elsewhere/a.md"], "a user cmd-click may open a file outside the worktree: it is the user's act")
    }
    @Test func missingIsNoTabAndNoSizeChange() throws {
        let r = try ReaderRig(); let s = try r.session()
        r.model.perform(.toggleReader); #expect(r.size == .hidden)
        r.link("does/not/exist.md", in: s)
        r.link("", in: s); r.link("mailto:a@b.co", in: s); r.link("javascript:alert(1)", in: s)
        #expect(r.reader().tabs.isEmpty && r.size == .hidden && r.urls.calls.isEmpty)
        r.probe.files[r.wt + "/dir"] = .directory
        r.link("dir", in: s)
        #expect(r.reader().tabs.isEmpty && r.size == .hidden, "a directory is a silent no-op")
    }
    @Test func unknownTerminalIdIsHarmless() throws {
        let r = try ReaderRig(); _ = try r.session()
        _ = r.addFile("a.md")
        r.link("a.md", in: "no-such-terminal")
        r.link("a.md", in: "dock:nope:1")
        #expect(r.reader().tabs.isEmpty)
    }
    @Test func httpGoesToUrlOpeningAndLeavesTheReaderAlone() throws {
        let r = try ReaderRig(); let s = try r.session()
        r.model.perform(.toggleReader)
        r.link("https://example.com/a?b=c", in: s, kind: .osc8)
        #expect(r.urls.calls == [.browser(URL(string: "https://example.com/a?b=c")!)])
        #expect(r.reader().tabs.isEmpty && r.size == .hidden, "reader untouched")
    }
    @Test func openingWhileHiddenRevealsAtSide() throws {
        let r = try ReaderRig(); let s = try r.session()
        _ = r.addFile("a.md")
        r.model.perform(.toggleReader); #expect(r.size == .hidden)
        r.link("a.md", in: s)
        #expect(r.size == .side && r.reader().tabs.count == 1)
    }
    @Test func openingWhileHiddenWithFocusRestoreRevealsAtFocus() throws {
        let r = try ReaderRig(); let s = try r.session()
        _ = r.addFile("a.md")
        r.model.perform(.readerCycleSize); #expect(r.size == .focus)
        r.model.perform(.toggleReader); r.link("a.md", in: s)
        #expect(r.size == .focus, "reveal returns to the restore size")
    }
    @Test func openingKeepsSideAndFocusAsTheyAre() throws {
        let r = try ReaderRig(); let s = try r.session()
        _ = r.addFile("a.md"); _ = r.addFile("b.md")
        r.link("a.md", in: s); #expect(r.size == .side)
        r.model.perform(.readerCycleSize); r.link("b.md", in: s); #expect(r.size == .focus)
    }
    @Test func projectTabOpensItsOwnSlot() throws {
        let r = try ReaderRig(); let s = try r.session()
        _ = r.addFile("a.md")
        r.model.select(tab: .project)
        #expect(r.model.readerProjectSlot.size == .hidden)
        r.link("a.md", in: s)
        #expect(r.model.readerProjectSlot.size != .hidden, "Project tab: also opens the reader for that tab")
        #expect(r.reader().tabs.count == 1)
    }
    @Test func openWhileFullStaysFull() throws {
        let r = try ReaderRig(); let s = try r.session()
        _ = r.addFile("a.md"); r.enterFull()
        r.link("a.md", in: s)
        #expect(r.size == .full)
    }
    @Test func hoverIsANoOp() throws {
        let r = try ReaderRig(); let s = try r.session()
        r.model.terminalHoverLinkChanged("src/Foo.swift", in: s); r.model.terminalHoverLinkChanged(nil, in: s)
        #expect(r.reader().tabs.isEmpty && r.urls.calls.isEmpty)
    }
    @Test func theShellIsTheTerminalLinkHandler() { #expect((ShellModel.self as Any) is any TerminalLinkHandling.Type) }
}
