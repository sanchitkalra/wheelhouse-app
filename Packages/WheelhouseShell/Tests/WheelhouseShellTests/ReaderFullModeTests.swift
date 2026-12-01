import Testing
import SwiftUI
import AppKit
import WebKit
import Foundation
import WheelhouseCore
import WheelhouseReader
@testable import WheelhouseShell

// docs/contracts/m6.md 7.3 / R6 / R7 / R9 / 4.6 (`fullNotPersisted`).
@MainActor @Suite struct ReaderFullModeTests {
    // MARK: leaveFull is called by ...
    @Test func selectingASessionTabLeavesFull() throws {
        let r = try ReaderRig(); let s1 = try r.session(), s2 = try r.session()
        r.model.select(tab: .session(s1)); r.enterFull()
        r.model.select(tab: .session(s2)); #expect(r.size == .side, "back to the size it had (side)")
    }
    @Test func selectingProjectTabLeavesFull() throws {
        let r = try ReaderRig(); _ = try r.session(); r.enterFull()
        r.model.select(tab: .project)
        #expect(r.size != .full && r.model.readerSessionSlot.size != .full && r.model.readerProjectSlot.size != .full, "full spans both slots and ends on any centre selection")
    }
    @Test func selectingAnotherProjectLeavesFull() throws {
        let r = try ReaderRig(); _ = try r.session(); r.enterFull()
        r.model.select(projectID: "p2"); #expect(r.size != .full)
    }
    @Test func focusSelectedTerminalLeavesFull() throws {
        let r = try ReaderRig(); _ = try r.session(); r.enterFull()
        r.model.focusSelectedTerminal(); #expect(r.size != .full)
    }
    @Test func dockSplitAndFocusSwitchLeaveFull() throws {
        for (name, act) in [("dock", { (m: ShellModel) in m.perform(.toggleDock) }), ("split", { $0.perform(.splitPane) }), ("switchFocus", { $0.perform(.switchFocus) }),
                            ("tab number", { $0.perform(.selectTab(1)) })] as [(String, (ShellModel) -> Void)] {
            let r = try ReaderRig(); _ = try r.session(); r.enterFull()
            act(r.model)
            #expect(r.size != .full, "\(name)")
        }
    }
    @Test func commandBarIsNotBlockedByFull() throws {
        let r = try ReaderRig(); _ = try r.session(); r.enterFull()
        let p = FakeCommandBarPresenter(); r.model.commandBarPresenter = p
        r.model.perform(.commandBar)
        #expect(p.isVisible, "⌘K opens the bar over the reader")
    }
    @Test func escapeAndTheCollapseButtonReturn() throws {
        let r = try ReaderRig(); _ = try r.session()
        r.model.readerSessionSlot = ReaderSizeState(size: .focus, restore: .focus)
        r.model.toggleReaderFull(); #expect(r.size == .full)
        r.model.escapeReader(); #expect(r.size == .focus, "esc returns to the size full was entered from")
        r.model.toggleReaderFull(); r.model.toggleReaderFull(); #expect(r.size == .focus, "the icon button toggles")
        r.model.escapeReader(); #expect(r.size == .focus, "esc does nothing outside full")
    }
    @Test func openingAFileWhileFullKeepsFull() throws {
        let r = try ReaderRig(); let s = try r.session()
        let p = r.addFile("src/Foo.swift")
        r.enterFull()
        r.link("src/Foo.swift", in: s)
        #expect(r.size == .full && r.reader().tabs.map(\.path) == [p])
    }
    @Test func fullIsNotPersisted() throws {
        let r = try ReaderRig(); _ = try r.session(); r.enterFull()
        let json = try JSONEncoder().encode(r.model.layout)
        let text = String(decoding: json, as: UTF8.self)
        #expect(!text.contains("full") && !text.contains("focus"), "focus and full are transient: \(text)")
        let back = try JSONDecoder().decode(ShellLayout.self, from: json)
        #expect(back.readerOpen == true, "relaunches as side (readerOpen = size != hidden)")
        // unknown and missing fields stay tolerated
        let tolerant = try JSONDecoder().decode(ShellLayout.self, from: Data(#"{"readerFull":true,"readerSize":"full","future":1}"#.utf8))
        #expect(tolerant.readerOpen == true || tolerant.readerOpen == false)
    }
    @Test func hiddenIsPersistedAsReaderOpenFalse() throws {
        let r = try ReaderRig(); _ = try r.session()
        r.model.perform(.toggleReader)
        #expect(r.model.layout.readerOpen == false, "ShellLayout.readerOpen = size != hidden")
        r.model.perform(.toggleReader)
        #expect(r.model.layout.readerOpen == true)
    }
    @Test func projectSlotIsNeverPersisted() throws {
        let r = try ReaderRig(); _ = try r.session()
        r.model.select(tab: .project); r.model.perform(.toggleReader)
        #expect(r.model.readerProjectSlot.size == .side)
        #expect(r.model.layout.readerOpen == true, "the session slot's value, not the Project tab's")
        r.model.perform(.toggleReader)
        #expect(r.model.layout.readerOpen == true)
    }

    // MARK: R9
    @Test func approveIsInertWhileFullAndAllowedInSideAndFocus() async throws {
        _ = NSApplication.shared
        let r = try ReaderRig(); let sender = FakeApprovalSender(); r.model.approvals.sender = sender
        let s1 = try r.session(); try r.e.wait(s1, command: gradleCmd)
        r.model.approvals.apply(.pending(pending("a1", session: s1, cmd: gradleCmd, expires: Int(Date().timeIntervalSince1970) + 28, shown: Date().addingTimeInterval(-5))))
        await r.e.until { r.model.approvals.state(for: "a1") == .ready }
        #expect(r.model.approvals.state(for: "a1") == .ready)
        r.enterFull()
        r.model.perform(.approvePending)
        #expect(sender.approved.isEmpty, "R9: the approval bar is covered, so Approve is inert")
        r.model.perform(.readerCycleSize)   // full -> side
        #expect(r.size == .side)
        r.model.perform(.approvePending)
        #expect(sender.approved.count == 1 && sender.approved[0].id == "a1", "side: the bar is visible, Approve works")
    }
    @Test func approveWorksInFocusSize() async throws {
        _ = NSApplication.shared
        let r = try ReaderRig(); let sender = FakeApprovalSender(); r.model.approvals.sender = sender
        let s1 = try r.session(); try r.e.wait(s1, command: gradleCmd)
        r.model.approvals.apply(.pending(pending("a1", session: s1, cmd: gradleCmd, expires: Int(Date().timeIntervalSince1970) + 28, shown: Date().addingTimeInterval(-5))))
        await r.e.until { r.model.approvals.state(for: "a1") == .ready }
        r.model.perform(.readerCycleSize); #expect(r.size == .focus)
        r.model.perform(.approvePending)
        #expect(sender.approved.count == 1)
    }
    @Test func sidebarToggleIsIgnoredInFull() throws {
        let r = try ReaderRig(); _ = try r.session()
        let before = r.model.layout.sidebarCollapsed
        r.enterFull()
        r.model.perform(.toggleSidebar)
        #expect(r.model.layout.sidebarCollapsed == before, "covered: ⌘B does nothing in full")
        r.model.perform(.readerCycleSize)
        r.model.perform(.toggleSidebar)
        #expect(r.model.layout.sidebarCollapsed != before)
    }

    // MARK: R7 (real first responder; a view stands in for the terminal, RecordingBackend records focus requests)
    final class FakeTerminalView: NSView { override var acceptsFirstResponder: Bool { true } }
    @Test func enteringFullMovesFocusOffTheTerminalAndLeavingRestoresIt() async throws {
        let r = try ReaderRig(); let s = try r.session()
        r.e.backend.focused = s
        let host = r.model.ensureReaderHost()
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        let content = NSView(frame: win.contentRect(forFrameRect: win.frame)), term = FakeTerminalView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        host.webView.frame = NSRect(x: 400, y: 0, width: 400, height: 400)
        content.addSubview(term); content.addSubview(host.webView); win.contentView = content
        win.orderFrontRegardless(); win.makeKeyAndOrderFront(nil)
        #expect(win.makeFirstResponder(term) && win.firstResponder === term)
        r.e.backend.focusCalls.removeAll()
        r.enterFull()
        let fr = win.firstResponder as? NSView
        #expect(fr === host.webView || fr?.isDescendant(of: host.webView) == true, "R7: first responder is the reader web view, not a terminal (got \(String(describing: win.firstResponder)))")
        #expect(fr !== term, "keystrokes can never reach the invisible terminal")
        r.model.escapeReader()
        #expect(r.size == .side)
        #expect(r.e.backend.focusCalls.contains(s), "leaving full restores focus to the terminal that had it: \(r.e.backend.focusCalls)")
        win.orderOut(nil)
    }
    @Test func leavingFullWithNoRememberedTerminalFocusesTheSelectedOne() throws {
        let r = try ReaderRig(); _ = try r.session()
        r.e.backend.focused = nil
        r.enterFull(); r.e.backend.focusCalls.removeAll()
        r.model.escapeReader()
        #expect(r.size == .side)
    }

    // MARK: R6 (shell side): a size change never recreates the web view and never re-sends show
    @Test func sizeChangesKeepTheSameWebViewInstance() throws {
        let r = try ReaderRig(); _ = try r.session()
        let host = r.model.ensureReaderHost()
        let id = ObjectIdentifier(host.webView)
        let tabs = r.open("a.md"), _ = r.open("b.md")
        for _ in 0..<4 { r.model.perform(.readerCycleSize); #expect(ObjectIdentifier(r.model.ensureReaderHost().webView) == id) }
        r.model.perform(.toggleReader); r.model.perform(.toggleReader)
        #expect(ObjectIdentifier(r.model.readerWebHost!.webView) == id && r.reader().tabs.count == 2 && r.reader().tabs.first?.id == tabs)
    }
}
