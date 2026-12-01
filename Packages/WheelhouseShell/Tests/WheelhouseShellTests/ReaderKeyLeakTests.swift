import Testing
import SwiftUI
import AppKit
import WebKit
import Foundation
import WheelhouseReader
@testable import WheelhouseShell

// docs/contracts/m6.md R8 / 7.3: keys do not leak either way. (UI-level `stdin.log` proofs are in Tests/UI: testReaderKeysDoNotLeakToTerminal.)
@MainActor @Suite struct ReaderKeyLeakTests {
    static func key(_ code: UInt16, _ chars: String, win: NSWindow? = nil, mods: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win?.windowNumber ?? 0,
                         context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    }
    @Test func escapeIsConsumedOnlyInFull() throws {
        _ = NSApplication.shared
        let view = ReaderWebView(frame: .zero, configuration: WKWebViewConfiguration())
        var calls = 0, consume = false
        view.escapeHandler = { calls += 1; return consume }
        view.keyDown(with: Self.key(53, "\u{1B}"))
        #expect(calls == 1, "Esc is offered to the model")
        consume = true
        view.keyDown(with: Self.key(53, "\u{1B}"))
        #expect(calls == 2)
        for (code, ch) in [(0, "a"), (36, "\r"), (49, " "), (126, "\u{F700}"), (125, "\u{F701}"), (116, "\u{F72C}"), (121, "\u{F72D}"), (48, "\t")] as [(UInt16, String)] {
            view.keyDown(with: Self.key(code, ch))
        }
        #expect(calls == 2, "every other key goes to super, never to the escape handler")
    }
    @Test func readerOnlyKeysNeedAReaderContext() throws {
        // terminal focused, nothing to act on: the reader-only commands are disabled, so the keys are swallowed rather than typed
        let r = try ReaderRig(); _ = try r.session()
        let st = r.model.readerKeyState
        #expect(KeyRouting.behaviour(.readerOutline, in: .terminal, reader: st) == .ignored)
        #expect(KeyRouting.behaviour(.readerNextTab, in: .terminal, reader: st) == .ignored)
        #expect(KeyRouting.behaviour(.readerPreviousTab, in: .terminal, reader: st) == .ignored)
        #expect(KeyRouting.behaviour(.readerToggleDiff, in: .terminal, reader: st) == .ignored)
        let before = (r.model.readerOutlineOpen, r.reader().activeID, r.size)
        for s in [AppShortcut.readerOutline, .readerNextTab, .readerPreviousTab, .readerToggleDiff] { r.model.perform(s) }
        #expect(before == (r.model.readerOutlineOpen, r.reader().activeID, r.size), "no tab, no outline, no size change")
    }
    @Test func shellCommandsDisableReaderOnlyItemsOutsideTheirContext() {
        let src = SourceFiles.text("ShellCommands.swift")
        #expect(src.contains(".disabled(") && src.contains("behaviour("), "menu items are disabled by the routing table (they swallow their key)")
        for n in ["readerOutline", "readerNextTab", "readerPreviousTab", "readerToggleDiff"] {
            #expect(src.contains(n), "\(n) has an enabling rule or a menu item")
        }
        #expect(src.contains("readerKeyState") || src.contains("reader:"), "the enabling rule consults the reader state")
    }
    @Test func theReaderPackageCannotReachATerminal() throws {
        let pkg = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("WheelhouseReader")
        let manifest = try String(contentsOf: pkg.appendingPathComponent("Package.swift"), encoding: .utf8)
        #expect(!manifest.contains("WheelhouseTerminal") && !manifest.contains("WheelhouseShell") && !manifest.contains("GhosttyKit"), "WheelhouseReader has no path to a terminal")
        let web = try FileManager.default.contentsOfDirectory(atPath: pkg.appendingPathComponent("Sources/WheelhouseReader/Web").path)
        for f in web where f.hasSuffix(".swift") {
            let t = try String(contentsOf: pkg.appendingPathComponent("Sources/WheelhouseReader/Web/\(f)"), encoding: .utf8)
            #expect(!t.contains("override func performKeyEquivalent"), "\(f): the main menu keeps first refusal (M5)")
            #expect(!t.contains("TerminalHost") && !t.contains("import WheelhouseTerminal"))
        }
    }
    @Test func readerWebViewOverridesKeyDownButNotPerformKeyEquivalent() throws {
        let t = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("WheelhouseReader/Sources/WheelhouseReader/Web/WebReaderHost.swift"), encoding: .utf8)
        #expect(t.contains("override func keyDown"))
        #expect(!t.contains("override func performKeyEquivalent"), "untouched: the main menu keeps first refusal")
    }
    @Test func noPlainKeyIsAnAppShortcut() {
        for s in AppShortcut.all { #expect(!s.chord.modifiers.isEmpty, "\(s.title): plain arrows/space/PgUp/PgDn must reach the web view or the terminal") }
    }
    @Test func readerHasNoKeyForwardingToTerminals() {
        for f in SourceFiles.all where f.name.hasPrefix("Reader") || f.name.hasPrefix("NeedsYou") {
            #expect(!f.text.contains("sendText") && !f.text.contains("ghostty_surface_key") && !f.text.contains(".keyDown(with"), "\(f.name) forwards keys")
        }
    }
}
