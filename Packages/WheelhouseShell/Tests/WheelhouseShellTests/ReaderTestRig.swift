import Testing
import SwiftUI
import AppKit
import Foundation
import WheelhouseCore
import WheelhouseReader
import WheelhouseTerminal
@testable import WheelhouseShell

// M6 shell-level test rig: the M4/M5 ShellEnv (in-memory store, recording backend, no git, no terminal, no network) plus fake reader services.
// Paths are fake; the repo is "p1" at /code/pay-b1 (see ShellEnv).

@MainActor final class ReaderRig {
    let e: ShellEnv
    let probe = FakeFileProbe(), loader = FakeLoader(), urls = FakeURLOpener(), diffs = FakeDiffProvider(), watcher = FakeFileWatcher()
    let grants = FileGrants()
    let wt = "/code/pay-b1"
    var model: ShellModel { e.model }
    init() throws {
        e = try ShellEnv()
        e.model.readerServices = ReaderServices(grants: grants, probe: probe, loader: loader, watcher: watcher, diffs: diffs, urls: urls)
    }
    /// A running agent session selected in the centre (terminal id == session id).
    @discardableResult func session() throws -> String { try e.runSession() }
    func addFile(_ rel: String, text: String = "# hi\n") -> String {
        let p = wt + "/" + rel
        probe.files[p] = .regular; loader.texts[p] = text
        return p
    }
    func reader(_ project: String = "p1") -> ReaderModel { model.readerModel(forProject: project) }
    @discardableResult func open(_ rel: String, text: String = "# hi\n", project: String = "p1") -> String? {
        let p = addFile(rel, text: text)
        return reader(project).open(.file(path: p, line: nil, column: nil), origin: .userAction, worktree: wt)
    }
    /// Contract-level view of the slots (4.6): full spans both, otherwise the Project tab uses its own slot.
    var size: ReaderSize {
        if model.readerSessionSlot.size == .full || model.readerProjectSlot.size == .full { return .full }
        return model.selectedTab == .project ? model.readerProjectSlot.size : model.readerSessionSlot.size
    }
    /// Enters full from the current size through the header icon (restore = the size it was entered from).
    func enterFull() { model.toggleReaderFull(); #expect(size == .full) }
    func link(_ raw: String, in terminal: String, kind: TerminalLinkKind = .text) { model.terminalDidActivateLink(TerminalLink(raw: raw, kind: kind), in: terminal) }
}
