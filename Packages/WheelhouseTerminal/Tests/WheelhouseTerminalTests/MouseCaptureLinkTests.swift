import Testing
import AppKit
import GhosttyKit
@testable import WheelhouseTerminal

/// Records Ghostty's link callbacks with terminal mouse reporting enabled.
@MainActor
@Suite(.serialized) struct MouseCaptureLinkTests {
    static let path = "/Users/someone/work/docs/plan.md"
    static let line = "edited /Users/someone/work/docs/plan.md now"
    static let combinations: [(String, NSEvent.ModifierFlags)] = [
        ("none", []), ("cmd", .command), ("shift", .shift),
        ("cmd+shift", [.command, .shift]), ("ctrl", .control), ("alt", .option),
    ]

    // Match TerminalSurfaceView.mods(_:), including combined NSEvent flags.
    func mods(_ flags: NSEvent.ModifierFlags) -> ghostty_input_mods_e {
        var m: UInt32 = 0
        if flags.contains(.shift) { m |= GHOSTTY_MODS_SHIFT.rawValue }
        if flags.contains(.control) { m |= GHOSTTY_MODS_CTRL.rawValue }
        if flags.contains(.option) { m |= GHOSTTY_MODS_ALT.rawValue }
        if flags.contains(.command) { m |= GHOSTTY_MODS_SUPER.rawValue }
        if flags.contains(.capsLock) { m |= GHOSTTY_MODS_CAPS.rawValue }
        return ghostty_input_mods_e(m)
    }

    func run(_ tag: String, modes: String) async throws -> [(String, Bool, Bool)] {
        _ = NSApplication.shared
        let id = UUID().uuidString.prefix(6)
        // Keep the working harness's cat/script launch pattern, with fixtures inside Tests.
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
        let cmd = ghostty_input_mods_e(GHOSTTY_MODS_SUPER.rawValue)
        func at(_ col: Int, _ row: Int, _ m: ghostty_input_mods_e) {
            ghostty_surface_mouse_pos(s, 8 + (Double(col) + 0.5) * cw, 6 + (Double(row) + 0.5) * ch, m)
        }
        // Calibrate this surface on the first line before the child enables mouse reporting.
        var base = 0
        if let rg = Self.line.range(of: "/Users") {
            let col = Self.line.distance(from: Self.line.startIndex, to: rg.lowerBound)
            for b in 0...3 {
                hovered = nil; at(col, b, cmd); try await Task.sleep(for: .milliseconds(300))
                if hovered != nil { base = b; break }
            }
            at(Int(size.columns) - 1, Int(size.rows) - 1, cmd); try await Task.sleep(for: .milliseconds(200))
        }
        // Allow the second cat to enable the requested modes and print the target.
        try await Task.sleep(for: .milliseconds(2500))
        // Walk the text and wrap at columns, as in LinkDetectionRealSurfaceTests.run.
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
        var screenText = ghostty_text_s()
        let selection = ghostty_selection_s(
            top_left: ghostty_point_s(tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_EXACT, x: 0, y: UInt32(hr)),
            bottom_right: ghostty_point_s(tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_EXACT, x: UInt32(size.columns) - 1, y: UInt32(hr)),
            rectangle: false)
        var screenRow = "<read failed>"
        if ghostty_surface_read_text(s, selection, &screenText) {
            screenRow = String(String(cString: screenText.text).prefix(80))
            ghostty_surface_free_text(s, &screenText)
        }
        print("MOUSECAPTURE mode=\(tag) row=\(hr) col=\(hc) text=\(String(reflecting: screenRow))")
        var results: [(String, Bool, Bool)] = []
        for (label, flags) in Self.combinations {
            let m = mods(flags)
            hovered = nil; opened = nil
            at(hc, hr, m); try await Task.sleep(for: .milliseconds(250))
            let h = hovered == Self.path
            ghostty_surface_mouse_button(s, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_LEFT, m)
            ghostty_surface_mouse_button(s, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_LEFT, m)
            try await Task.sleep(for: .milliseconds(250))
            let o = opened == Self.path
            print("MOUSECAPTURE mode=\(tag) mods=\(label) hover=\(h) open=\(o)")
            results.append((label, h, o))
            at(Int(size.columns) - 1, Int(size.rows) - 1, m); try await Task.sleep(for: .milliseconds(200))
        }
        return results
    }

    @Test func mouseReportingModifierMatrix() async throws {
        let control = try await run("off", modes: "")
        let cmd = control.first { $0.0 == "cmd" }
        #expect(cmd?.1 == true && cmd?.2 == true, "without mouse reporting cmd must hover and open the path")
        _ = try await run("1000+1006", modes: "\u{1B}[?1000h\u{1B}[?1006h")
        _ = try await run("1000+1003+1006", modes: "\u{1B}[?1000h\u{1B}[?1003h\u{1B}[?1006h")
        _ = try await run("1000+1002+1003+1006", modes: "\u{1B}[?1000h\u{1B}[?1002h\u{1B}[?1003h\u{1B}[?1006h")
    }
}
