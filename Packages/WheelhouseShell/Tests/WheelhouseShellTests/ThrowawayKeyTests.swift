import Testing
import SwiftUI
import Foundation
@testable import WheelhouseCore
@testable import WheelhouseShell

// docs/contracts/mt.md section 6: ⇧⌘N = New Throwaway Session, in the same registry/table as every other shortcut.

@MainActor @Suite struct ThrowawayKeyTests {
    func rig(focus: String?) throws -> (ShellEnv, FakeCommandBarPresenter, String) {
        let e = try ShellEnv(); let p = FakeCommandBarPresenter(); e.model.commandBarPresenter = p
        let s1 = try e.runSession()
        e.backend.focused = focus.map { $0 == "agent" ? s1 : $0 }
        return (e, p, s1)
    }

    @Test func newThrowawayChordIsFreeAndUnique() {
        let s = AppShortcut.newThrowaway
        #expect(s.chord.key.character == "n" && s.chord.modifiers == [.command, .shift] && s.title == "New Throwaway Session")
        #expect(AppShortcut.all.filter { $0.chord.key.character == "n" && $0.chord.modifiers == [.command, .shift] } == [.newThrowaway])
        #expect(AppShortcut.all.contains(.newThrowaway))
        #expect(AppShortcut.all.filter { $0.title == s.title }.count == 1)
    }

    @Test func newThrowawayHasRowInEveryContext() {
        for c in KeyContext.allCases {
            let b = KeyRouting.behaviour(.newThrowaway, in: c)
            switch c {
            case .terminal, .dock, .reader: #expect(b == .run, "\(c)")
            case .sheet, .commandBar: #expect(b == .ignored, "\(c)")
            }
        }
    }

    @Test func newThrowawayIgnoredInSheetAndBar() throws {
        let (e, p, _) = try rig(focus: "agent")
        e.model.hooksSheetOpen = true
        e.model.perform(.newThrowaway)
        #expect(!e.model.agentPickerOpen && e.model.agentPickerThrowawayRepoID == nil, "ignored under a sheet")
        e.model.hooksSheetOpen = false
        e.model.openCommandBar(); #expect(p.isVisible)
        e.model.perform(.newThrowaway)
        #expect(!e.model.agentPickerOpen && e.model.agentPickerThrowawayRepoID == nil, "ignored with the bar open")
        #expect(e.backend.started.count == 1 && e.model.dockCommand.seq == 0)
    }

    @Test(arguments: ["agent", "dock:p1:1"]) func newThrowawayOpensPickerFromTerminalAndDock(focus: String) throws {
        let (e, _, _) = try rig(focus: focus)
        let seq = e.model.dockCommand.seq, started = e.backend.started
        e.model.perform(.newThrowaway)
        #expect(e.model.agentPickerOpen && e.model.agentPickerThrowawayRepoID == "r1" && e.model.pickerThrowawayRepoID == "r1")
        #expect(e.model.dockCommand.seq == seq, "never a dock shell, unlike ⌘T")
        #expect(e.backend.started == started && e.backend.shells.isEmpty, "nothing was started or typed into a terminal")
        #expect(try e.rowCount() == 0, "the picker alone writes nothing")
    }

    @Test func newThrowawayOpensPickerFromReader() throws {
        let (e, _, _) = try rig(focus: "agent")
        e.model.readerHasFocus = true
        #expect(e.model.keyContext == .reader)
        e.model.perform(.newThrowaway)
        #expect(e.model.agentPickerOpen && e.model.agentPickerThrowawayRepoID == "r1")
    }

    @Test func newThrowawayDisabledWithoutRepo() {
        let d = UserDefaults(suiteName: "wheelhouse.tw.\(UUID().uuidString)") ?? .standard
        let m = ShellModel(defaults: d)
        #expect(m.throwawayContextRepo == nil)
        m.perform(.newThrowaway)
        #expect(!m.agentPickerOpen)
        // the menu item's extra enablement (SwiftUI Commands cannot be introspected: structural check, like the other shortcuts)
        let src = SourceFiles.text("ShellCommands.swift")
        #expect(src.contains("case .newThrowaway:") && src.contains("throwawayContextRepo != nil"))
    }

    @Test func shellCommandsListNewThrowaway() throws {
        let src = SourceFiles.text("ShellCommands.swift")
        let a = try #require(src.range(of: "item(.newSession)")), b = try #require(src.range(of: "item(.newThrowaway)"))
        let p = try #require(src.range(of: "item(.newProject)"))
        #expect(p.lowerBound < a.lowerBound && a.lowerBound < b.lowerBound, "File > New group: project, session, throwaway")
        #expect(src.contains("replacing: .newItem"))
    }

    @Test func plainCommandNStillNewProject() throws {
        #expect(AppShortcut.newProject.chord.key.character == "n" && AppShortcut.newProject.chord.modifiers == .command)
        let (e, _, _) = try rig(focus: "agent")
        e.model.perform(.newProject)
        #expect(e.model.newProjectSheet != nil && !e.model.agentPickerOpen && e.model.agentPickerThrowawayRepoID == nil)
    }
}
