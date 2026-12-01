import Testing
import AppKit
import GhosttyKit
@testable import WheelhouseTerminal

/// Exercises the view's mouse event path against a real Ghostty surface.
@MainActor
@Suite(.serialized) struct MouseCmdBypassTests {
    static let path = "/Users/someone/work/docs/plan.md"
    static let line = "edited /Users/someone/work/docs/plan.md now"

    func run(modes: String, flags: NSEvent.ModifierFlags) async throws -> (String?, String?) {
        _ = NSApplication.shared
        let id = UUID().uuidString.prefix(6)
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
        let calibration = "\(dir)/mousecapture-\(id)-cal.txt"
        let data = "\(dir)/mousecapture-\(id).txt", script = "\(dir)/mousecapture-\(id).sh"
        defer {
            try? FileManager.default.removeItem(atPath: calibration)
            try? FileManager.default.removeItem(atPath: data)
            try? FileManager.default.removeItem(atPath: script)
        }
        try (Self.line + "\n").write(toFile: calibration, atomically: true, encoding: .utf8)
        try (modes + Self.line + "\n").write(toFile: data, atomically: true, encoding: .utf8)
        try "sleep 1.5; cat '\(calibration)'; sleep 2; cat '\(data)'; sleep 60\n".write(toFile: script, atomically: true, encoding: .utf8)
        let view = TerminalSurfaceView(TerminalLaunch(command: "sh '\(script)'", cwd: "/tmp"))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        win.contentView = view; win.orderFrontRegardless(); win.makeKeyAndOrderFront(nil); view.focusTerminal()
        try await Task.sleep(for: .milliseconds(2500))
        guard let s = view.surface else { throw CancellationError() }
        let size = ghostty_surface_size(s)
        let scale = Double(win.backingScaleFactor)
        let cw = Double(size.cell_width_px) / scale, ch = Double(size.cell_height_px) / scale
        var hovered: String?, opened: String?
        view.onHoverLink = { hovered = $0 }
        view.onOpenLink = { opened = $0.raw }
        func event(_ type: NSEvent.EventType, _ col: Int, _ row: Int, _ modifiers: NSEvent.ModifierFlags) -> NSEvent {
            let x = 8 + (Double(col) + 0.5) * cw, y = 6 + (Double(row) + 0.5) * ch
            let point = view.convert(NSPoint(x: x, y: view.bounds.height - y), to: nil)
            return NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: 0,
                                      windowNumber: win.windowNumber, context: nil, eventNumber: 0,
                                      clickCount: 1, pressure: 0)!
        }
        func move(_ col: Int, _ row: Int, _ modifiers: NSEvent.ModifierFlags) {
            view.mouseMoved(with: event(.mouseMoved, col, row, modifiers))
        }
        // Calibrate this surface on the first line before the child enables mouse reporting.
        var base = 0
        if let rg = Self.line.range(of: "/Users") {
            let col = Self.line.distance(from: Self.line.startIndex, to: rg.lowerBound)
            for b in 0...3 {
                hovered = nil; move(col, b, .command); try await Task.sleep(for: .milliseconds(300))
                if hovered != nil { base = b; break }
            }
            move(Int(size.columns) - 1, Int(size.rows) - 1, .command); try await Task.sleep(for: .milliseconds(200))
        }
        try await Task.sleep(for: .milliseconds(2500))
        // Walk both printed lines and wrap at the surface's columns, as in the matrix test.
        var row = 0, hit: (Int, Int)?
        for line in [Self.line, Self.line] {
            var col = 0, r = row
            let chars = Array(line), nd = Array("/Users")
            var i = 0
            while i < chars.count {
                if chars[i] == "\n" { r += 1; col = 0; i += 1; continue }
                if col == Int(size.columns) { r += 1; col = 0 }
                if row > 0, hit == nil, chars[i...].starts(with: nd) { hit = (col, r) }
                col += 1; i += 1
            }
            row = r + 1
        }
        guard let (hc, hr0) = hit else { throw CancellationError() }
        let hr = hr0 + base
        hovered = nil; opened = nil
        move(hc, hr, flags); try await Task.sleep(for: .milliseconds(250))
        let h = hovered
        view.mouseDown(with: event(.leftMouseDown, hc, hr, flags))
        view.mouseUp(with: event(.leftMouseUp, hc, hr, flags))
        try await Task.sleep(for: .milliseconds(250))
        return (h, opened)
    }

    @Test func commandBypassesMouseReporting() async throws {
        let modes = "\u{1B}[?1000h\u{1B}[?1002h\u{1B}[?1003h\u{1B}[?1006h"
        let cmd = try await run(modes: modes, flags: .command)
        #expect(cmd.0 == Self.path && cmd.1 == Self.path, "command must hover and open with mouse reporting enabled")
        let none = try await run(modes: modes, flags: [])
        #expect(none.0 == nil && none.1 == nil, "unmodified mouse input must not hover or open with mouse reporting enabled")
        let shell = try await run(modes: "", flags: .command)
        #expect(shell.0 == Self.path && shell.1 == Self.path, "command must still hover and open without mouse reporting")
    }
}
