import Testing
import SwiftUI
import AppKit
import Foundation
import WheelhouseCore
import WheelhouseReader
@testable import WheelhouseShell

// docs/contracts/m6.md 7.5. Table rows go through KeyRouting.behaviour (the static table plus ReaderKeyState for the enabling rules);
// effects go through ShellModel.perform. Chord/title rows are checked against the contract text, not against the implementation.

@MainActor @Suite struct ReaderShortcutTests {
    typealias K = ReaderKeyState
    static let readerOnly: [AppShortcut] = [.readerOutline, .readerNextTab, .readerPreviousTab, .readerToggleDiff]
    static let everything = K(full: false, visible: true, tabCount: 3, markdownContent: true, hasDiff: true)

    // MARK: registry
    @Test func newChordsAreExactlyTheContractOnes() {
        func chord(_ s: AppShortcut) -> String { "\(s.chord.key.character)|\(s.chord.modifiers.rawValue)" }
        let cs: EventModifiers = [.command, .shift]
        #expect(chord(.readerOutline) == "o|\(cs.rawValue)" && chord(.readerNextTab) == "]|\(cs.rawValue)")
        #expect(chord(.readerPreviousTab) == "[|\(cs.rawValue)" && chord(.readerToggleDiff) == "d|\(cs.rawValue)")
        #expect(chord(.readerCycleSize) == "\r|\(cs.rawValue)" && chord(.toggleReader) == "b|\(EventModifiers([.command, .option]).rawValue)")
        #expect(AppShortcut.readerCycleSize.title == "Reader Size: Side, Focus, Full")
    }
    @Test func theFourNewChordsWereFree() {
        let others = AppShortcut.all.filter { !Self.readerOnly.contains($0) }
        let taken = Set(others.map { "\($0.chord.key.character)|\($0.chord.modifiers.rawValue)" })
        for s in Self.readerOnly { #expect(!taken.contains("\(s.chord.key.character)|\(s.chord.modifiers.rawValue)"), "\(s.title) collides") }
        let all = AppShortcut.all.map { "\($0.chord.key.character)|\($0.chord.modifiers.rawValue)" }
        #expect(Set(all).count == all.count, "registryHasNoDuplicateChords, extended")
    }
    @Test func registryContainsEveryReaderShortcutOnce() {
        for s in [AppShortcut.toggleReader, .readerCycleSize, .readerOutline, .readerNextTab, .readerPreviousTab, .readerToggleDiff] {
            #expect(AppShortcut.all.filter { $0 == s }.count == 1, "\(s)")
        }
        #expect(AppShortcut.all.count == 27)
    }
    @Test func escIsNotARegistryEntry() {
        #expect(!AppShortcut.all.contains { $0.chord.key == .escape }, "a registry Esc would swallow the agent's Esc (decision 9)")
    }
    @Test func shellCommandsMatchRegistry() {
        let src = SourceFiles.text("ShellCommands.swift")
        for s in [AppShortcut.readerCycleSize, .readerOutline, .readerNextTab, .readerPreviousTab, .readerToggleDiff, .toggleReader] {
            #expect(src.contains("item(.\(s))"), "menu item for \(s)")
        }
        #expect(!src.contains("readerFocus"), "readerFocus was renamed readerCycleSize")
        for f in SourceFiles.all where f.name != "ShellCommands.swift" && f.name != "KeyRouting.swift" {
            #expect(!f.text.contains(".keyboardShortcut(s.chord"), "\(f.name): no other file binds a registry chord")
        }
    }
    @Test func keyContextHasReader() {
        #expect(KeyContext.allCases.contains(.reader) && KeyContext.allCases.count == 5)
    }

    // MARK: 7.5 table: sheet and command bar columns
    @Test func sheetIgnoresEveryReaderKey() {
        for s in AppShortcut.all { #expect(KeyRouting.behaviour(s, in: .sheet) == .ignored && KeyRouting.behaviour(s, in: .sheet, reader: Self.everything) == .ignored, "\(s.title)") }
    }
    @Test func commandBarRunsOnlyItsOwnKeys() {
        for s in AppShortcut.all {
            let want: KeyBehaviour = (s == .commandBar || s == .closeTab) ? .run : .ignored
            #expect(KeyRouting.behaviour(s, in: .commandBar) == want && KeyRouting.behaviour(s, in: .commandBar, reader: Self.everything) == want, "\(s.title)")
        }
    }

    // MARK: terminal / dock / reader columns
    @Test func alwaysRunKeysInEveryFocusContextEvenInFull() {
        let states = [K(), K(visible: true), K(full: true, visible: true), Self.everything, K(full: true, visible: true, tabCount: 2, markdownContent: true, hasDiff: true)]
        let always: [AppShortcut] = [.toggleReader, .readerCycleSize, .commandBar, .closeTab, .toggleDock, .switchFocus, .splitPane, .nextNeedsYou,
                                     .newSession, .newProject, .archiveProject, .reopenTab] + (1...9).map { .selectTab($0) }
        for c in [KeyContext.terminal, .dock, .reader] {
            for st in states { for s in always { #expect(KeyRouting.behaviour(s, in: c, reader: st) == .run, "\(s.title) in \(c) state \(st)") } }
        }
    }
    @Test func outlineNeedsAVisibleMarkdownContentTab() {
        for c in [KeyContext.terminal, .dock, .reader] {
            #expect(KeyRouting.behaviour(.readerOutline, in: c, reader: K(visible: true, markdownContent: true)) == .run)
            #expect(KeyRouting.behaviour(.readerOutline, in: c, reader: K(visible: true, tabCount: 3, markdownContent: false, hasDiff: true)) == .ignored, "code/other tab")
            #expect(KeyRouting.behaviour(.readerOutline, in: c, reader: K(visible: false, markdownContent: true)) == .ignored, "reader hidden")
            #expect(KeyRouting.behaviour(.readerOutline, in: c, reader: K()) == .ignored)
        }
    }
    @Test func tabCyclingNeedsVisibleReaderAndTwoTabs() {
        for s in [AppShortcut.readerNextTab, .readerPreviousTab] {
            #expect(KeyRouting.behaviour(s, in: .terminal, reader: K(visible: true, tabCount: 2)) == .run)
            #expect(KeyRouting.behaviour(s, in: .reader, reader: K(visible: true, tabCount: 5)) == .run)
            #expect(KeyRouting.behaviour(s, in: .terminal, reader: K(visible: true, tabCount: 1)) == .ignored, "< 2 tabs")
            #expect(KeyRouting.behaviour(s, in: .terminal, reader: K(visible: true, tabCount: 0)) == .ignored)
            #expect(KeyRouting.behaviour(s, in: .terminal, reader: K(visible: false, tabCount: 5)) == .ignored, "reader hidden")
        }
    }
    @Test func diffToggleNeedsAnActiveTabWithChanges() {
        for c in [KeyContext.terminal, .dock, .reader] {
            #expect(KeyRouting.behaviour(.readerToggleDiff, in: c, reader: K(visible: true, tabCount: 1, hasDiff: true)) == .run)
            #expect(KeyRouting.behaviour(.readerToggleDiff, in: c, reader: K(visible: true, tabCount: 1, hasDiff: false)) == .ignored)
            #expect(KeyRouting.behaviour(.readerToggleDiff, in: c, reader: K(visible: false, hasDiff: true)) == .ignored)
        }
    }
    @Test func sidebarToggleIsIgnoredInFullOnly() {
        for c in [KeyContext.terminal, .dock, .reader] {
            #expect(KeyRouting.behaviour(.toggleSidebar, in: c, reader: K(visible: true)) == .run)
            #expect(KeyRouting.behaviour(.toggleSidebar, in: c, reader: K()) == .run)
            #expect(KeyRouting.behaviour(.toggleSidebar, in: c, reader: K(full: true, visible: true)) == .ignored, "covered (R9 sibling)")
        }
    }
    @Test func approveIsIgnoredInFullAndAllowedInSideAndFocus() {
        for c in [KeyContext.terminal, .dock, .reader] {
            #expect(KeyRouting.behaviour(.approvePending, in: c, reader: K(full: true, visible: true)) == .ignored, "R9")
            #expect(KeyRouting.behaviour(.approvePending, in: c, reader: K(visible: true)) == .run, "side/focus: the bar is visible")
            #expect(KeyRouting.behaviour(.approvePending, in: c, reader: K()) == .run, "hidden: m5 behaviour")
        }
    }
    @Test func withoutReaderStateTheStaticTableIsTheM5One() {
        for s in AppShortcut.all { for c in [KeyContext.terminal, .dock, .reader] { #expect(KeyRouting.behaviour(s, in: c) == .run, "\(s.title)") } }
    }

    // MARK: effects through ShellModel.perform
    @Test func toggleHidesAndShows() throws {
        let r = try ReaderRig(); _ = try r.session()
        #expect(r.size == .side)
        r.model.perform(.toggleReader); #expect(r.size == .hidden)
        r.model.perform(.toggleReader); #expect(r.size == .side)
    }
    @Test func cycleOrderAndFromHidden() throws {
        let r = try ReaderRig(); _ = try r.session()
        var seen = [r.size]
        for _ in 0..<3 { r.model.perform(.readerCycleSize); seen.append(r.size) }
        #expect(seen == [.side, .focus, .full, .side])
        r.model.perform(.toggleReader); #expect(r.size == .hidden)
        r.model.perform(.readerCycleSize); #expect(r.size == .focus, "from hidden opens at focus (plan, answer 2)")
    }
    @Test func slotsIndependent() throws {
        let r = try ReaderRig(); _ = try r.session()
        #expect(r.model.readerProjectSlot.size == .hidden, "the Project tab starts collapsed")
        r.model.select(tab: .project)
        #expect(r.size == .hidden)
        r.model.perform(.toggleReader)
        #expect(r.model.readerProjectSlot.size == .side && r.model.readerSessionSlot.size == .side)
        r.model.perform(.toggleReader)
        #expect(r.model.readerProjectSlot.size == .hidden && r.model.readerSessionSlot.size == .side, "the session slot is untouched by the Project tab")
        r.model.select(tab: .session(r.e.manager.sessions.keys.sorted().first ?? ""))
    }
    @Test func tabCyclingEffect() async throws {
        let r = try ReaderRig(); _ = try r.session()
        let a = r.open("a.md"), b = r.open("b.md"), c = r.open("c.md")
        r.reader().activate(a!)
        r.model.perform(.readerNextTab); #expect(r.reader().activeID == b)
        r.model.perform(.readerNextTab); #expect(r.reader().activeID == c)
        r.model.perform(.readerPreviousTab); #expect(r.reader().activeID == b)
        r.model.perform(.toggleReader)                         // hidden
        r.model.perform(.readerNextTab); #expect(r.reader().activeID == b, "ignored when the reader is hidden")
        r.model.perform(.toggleReader)
        let solo = try ReaderRig(); _ = try solo.session()
        let only = solo.open("only.md")
        solo.model.perform(.readerNextTab); solo.model.perform(.readerPreviousTab)
        #expect(solo.reader().activeID == only, "ignored with fewer than 2 tabs")
    }
    @Test func diffToggleOnlyWithChanges() async throws {
        let r = try ReaderRig(); _ = try r.session()
        let p = r.addFile("Foo.swift", text: "let a = 1\n")
        r.diffs.diffs[p] = FileDiff(path: p, status: .modified, baseLabel: "main")
        let id = r.reader().open(.file(path: p, line: nil, column: nil), origin: .userAction, worktree: r.wt)
        await waitUntil { if case .changes = r.reader().activeTab?.hasDiff { true } else { false } }
        r.model.perform(.readerToggleDiff); #expect(r.reader().activeTab?.mode == .diff)
        r.model.perform(.readerToggleDiff); #expect(r.reader().activeTab?.mode == .content)
        let plain = r.open("plain.swift", text: "let b = 2\n")
        await waitUntil { r.reader().tabs.first { $0.id == plain }?.hasDiff == DiffAvailability.none }
        r.model.perform(.readerToggleDiff)
        #expect(r.reader().activeTab?.mode == .content, "no changes against base: the key does nothing")
        _ = id
    }
    @Test func outlineOnlyWithAMarkdownContentTab() async throws {
        let r = try ReaderRig(); _ = try r.session()
        let code = r.open("a.swift", text: "let a = 1\n")
        await waitUntil { r.reader().tabs.first { $0.id == code }?.load == .ready }
        r.model.perform(.readerOutline)
        #expect(!r.model.readerOutlineOpen, "outline needs a markdown tab")
        let md = r.open("a.md", text: "# T\n")
        await waitUntil { r.reader().tabs.first { $0.id == md }?.load == .ready }
        r.model.perform(.readerOutline)
        #expect(r.model.readerOutlineOpen, "from a terminal-focused window it opens the outline")
        r.model.readerOutlineOpen = false
        r.reader().setMode(.source, for: md!)
        r.model.perform(.readerOutline)
        #expect(!r.model.readerOutlineOpen, "source mode has no outline")
    }
    @Test func closeTabTargetFollowsContext() throws {
        let r = try ReaderRig(); let s = try r.session()
        _ = r.open("a.md"); _ = r.open("b.md")
        let centerBefore = r.model.center.tabs
        r.model.perform(.closeTab)   // terminal focused: unchanged behaviour, reader tabs untouched
        #expect(r.reader().tabs.count == 2, "terminal column: ⌘W is the session-tab close")
        _ = s; _ = centerBefore
        r.enterFull()                 // full = reader context
        r.model.perform(.closeTab)
        #expect(r.reader().tabs.count == 1, "reader focused: closes the active reader tab")
        r.model.perform(.closeTab)
        #expect(r.reader().tabs.isEmpty)
        let sessionTabs = r.model.center.tabs
        r.model.perform(.closeTab)
        #expect(r.model.center.tabs == sessionTabs, "with no reader tab, ⌘W closes nothing")
    }
}
