import Testing
import AppKit
import SwiftUI
@testable import WheelhouseTerminal

/// End to end through a REAL Ghostty surface: synthesized key events in, bytes the child process receives out (`cat -v` prints
/// control characters visibly: Esc = ^[).
@MainActor
@Suite(.serialized) struct KeyBytesTests {
    typealias Key = (code: UInt16, chars: String, plain: String, mods: NSEvent.ModifierFlags)

    func run(_ keys: [Key], kitty: Int? = nil) async throws -> String {
        _ = NSApplication.shared
        let out = "/tmp/keybytes-\(UUID().uuidString.prefix(6)).txt"
        let script = "/tmp/hk-kitty-\(UUID().uuidString.prefix(6)).py"   // a script file: Ghostty's command parsing mangles quotes
        let py = """
        import os, sys, tty, select, termios
        fd = 0
        tty.setraw(fd)
        \(kitty.map { "os.write(1, b'\\x1b[>\($0)u')" } ?? "")
        data = b''
        while True:
            r, _, _ = select.select([fd], [], [], 6.0 if not data else 0.8)
            if not r: break
            chunk = os.read(fd, 256)
            if not chunk: break
            data += chunk
            if data.endswith(b'\\x04') or data.endswith(b'CSI-DONE'): break
        open('\(out)', 'w').write(' '.join('%02x' % b for b in data))
        """
        if kitty != nil { try py.write(toFile: script, atomically: true, encoding: .utf8) }
        let view = TerminalSurfaceView(TerminalLaunch(command: kitty == nil ? "cat -v > \(out)" : "python3 \(script)", cwd: "/tmp"))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        win.contentView = view; win.orderFrontRegardless(); win.makeKeyAndOrderFront(nil); view.focusTerminal()
        try await Task.sleep(for: .milliseconds(2500))
        func press(_ k: Key) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: k.mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: win.windowNumber, context: nil, characters: k.chars, charactersIgnoringModifiers: k.plain,
                                            isARepeat: false, keyCode: k.code) {
                    type == .keyDown ? view.keyDown(with: e) : view.keyUp(with: e)
                }
            }
        }
        keys.forEach(press)
        if kitty == nil { press((36, "\r", "\r", [])); press((2, "\u{04}", "d", [.control])) }   // cat -v: Return flushes, ^D ends
        try await Task.sleep(for: .milliseconds(1500))
        return (try? String(contentsOfFile: out, encoding: .utf8)) ?? "<no output>"
    }

    @Test func plainKeysReachTheChild() async throws {   // control: the harness itself works
        let r = try await run([(0, "a", "a", []), (11, "b", "b", [])])
        print("KEYBYTES plain:", r)
        #expect(r.contains("ab"), "got \(r)")
    }
    @Test func shiftTabIsBacktab() async throws {
        let r = try await run([(48, "\u{19}", "\t", [.shift])])
        print("KEYBYTES shift+tab:", r)
        #expect(r.contains("^[[Z"), "got \(r)")
    }
    @Test func optionFIsAltF() async throws {
        let r = try await run([(3, "ƒ", "f", [.option])])
        print("KEYBYTES option+f:", r)
        #expect(r.contains("^[f"), "got \(r)")
    }
    @Test func optionTabAndControlKeys() async throws {
        let r = try await run([(48, "\t", "\t", [.option]), (40, "\u{0B}", "k", [.control])])
        print("KEYBYTES option+tab, ctrl+k:", r)
        #expect(r.contains("^[\t") && r.contains("^K"), "got \(r)")   // cat -v prints Tab literally
    }

    /// The real app path: the terminal lives inside a SwiftUI hierarchy and keys go through NSWindow.performKeyEquivalent first
    /// (SwiftUI's focus system can claim Tab / Shift+Tab there to move focus between controls). They must reach the terminal.
    func runThroughWindow(_ k: Key) async throws -> String {
        _ = NSApplication.shared
        let out = "/tmp/keybytes-\(UUID().uuidString.prefix(6)).txt"
        let host = NSHostingView(rootView: VStack { Button("other control") {}; TerminalView(TerminalLaunch(command: "cat -v > \(out)", cwd: "/tmp")) })
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        win.contentView = host; win.orderFrontRegardless(); win.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(2500))
        func find(_ v: NSView) -> TerminalSurfaceView? { (v as? TerminalSurfaceView) ?? v.subviews.lazy.compactMap(find).first }
        let term = try #require(find(host))
        term.focusTerminal()
        func deliver(_ chars: String, _ plain: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags) {
            guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: win.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: plain,
                                           isARepeat: false, keyCode: code) else { return }
            if !win.performKeyEquivalent(with: e) { term.keyDown(with: e) }   // what AppKit does: key equivalents first, then keyDown
        }
        deliver(k.chars, k.plain, k.code, k.mods)
        deliver("\r", "\r", 36, []); deliver("\u{04}", "d", 2, [.control])
        try await Task.sleep(for: .milliseconds(1500))
        return (try? String(contentsOfFile: out, encoding: .utf8)) ?? "<no output>"
    }
    @Test func shiftTabSurvivesTheWindowKeyEquivalentPass() async throws {
        let r = try await runThroughWindow((48, "\u{19}", "\t", [.shift]))
        print("KEYBYTES window shift+tab:", r)
        #expect(r.contains("^[[Z"), "got \(r)")
    }
    @Test func plainTabSurvivesTheWindowKeyEquivalentPass() async throws {
        let r = try await runThroughWindow((48, "\t", "\t", []))
        print("KEYBYTES window tab:", r)
        #expect(r.contains("\t"), "got \(r)")
    }

    /// Claude Code (ink) enables the kitty keyboard protocol; the same keys must still arrive usable in every flag level.
    @Test(arguments: [1, 3, 5, 15, 31]) func keysUnderKittyProtocol(flags: Int) async throws {
        let r = try await run([(48, "\u{19}", "\u{19}", [.shift]), (3, "ƒ", "f", [.option]), (36, "\r", "\r", [.shift])], kitty: flags)
        print("KEYBYTES kitty \(flags) hex: shift+tab, option+f, shift+return =>", r)
        // Regression: Shift used to be dropped (shift+Tab arrived as a plain Tab = 0x09, so Claude's permission-mode cycling never fired)
        // and Option composed characters (ƒ = c6 92) instead of acting as Alt.
        #expect(r.hasPrefix("1b 5b 39 3b 32 75"), "shift+tab must be CSI 9;2u, got \(r)")
        #expect(r.contains("1b 5b 31 30 32 3b 33 75"), "option+f must be CSI 102;3u (Alt+f), got \(r)")
        #expect(!r.contains("c6 92"), "option+f must not compose ƒ, got \(r)")
    }
}
