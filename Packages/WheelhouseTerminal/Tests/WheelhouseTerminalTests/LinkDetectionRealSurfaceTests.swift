import Testing
import AppKit
import GhosttyKit
@testable import WheelhouseTerminal

/// Implementer A's verification of Ghostty's built-in link detection through a REAL surface (contract 2.3). It prints one
/// `LINKDETECT` row per case: what hovering (cmd held) and cmd-clicking a point on the printed text made Ghostty report.
@MainActor
@Suite(.serialized) struct LinkDetectionRealSurfaceTests {
    struct Case { var label: String; var text: String; var needle: String; var expect: String? ; var nth = 0 }   // expect nil = "record only"

    /// Prints each case on its own line(s) in a surface `width` points wide; returns (columns, results).
    func run(_ cases: [Case], width: CGFloat) async throws -> (cols: Int, rows: [(Case, hover: String?, open: String?)]) {
        _ = NSApplication.shared
        let id = UUID().uuidString.prefix(6)
        let data = "/tmp/wheelhouse-linkdet-\(id).txt", script = "/tmp/wheelhouse-linkdet-\(id).sh"
        try (cases.map(\.text).joined(separator: "\n") + "\n").write(toFile: data, atomically: true, encoding: .utf8)
        try "sleep 1.5; cat \(data); sleep 60\n".write(toFile: script, atomically: true, encoding: .utf8)
        let view = TerminalSurfaceView(TerminalLaunch(command: "sh \(script)", cwd: "/tmp"))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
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
        func at(_ col: Int, _ row: Int) { ghostty_surface_mouse_pos(s, 8 + (Double(col) + 0.5) * cw, 6 + (Double(row) + 0.5) * ch, cmd) }
        var out: [(Case, String?, String?)] = [], row = 0
        // The first printed row is not always screen row 0: calibrate on the first case (a clear, detectable link).
        var base = 0
        if let f = cases.first, let rg = f.text.range(of: f.needle) {
            let col = f.text.distance(from: f.text.startIndex, to: rg.lowerBound)
            for b in 0...3 {
                hovered = nil; at(col, b); try await Task.sleep(for: .milliseconds(300))
                if hovered != nil { base = b; break }
            }
            at(Int(size.columns) - 1, Int(size.rows) - 1); try await Task.sleep(for: .milliseconds(200))   // leave, so the first case reports again
        }
        for c in cases {
            // locate the needle: walk characters, wrapping at `columns`
            var col = 0, r = row, hit: (Int, Int)?, seen = 0
            let chars = Array(c.text), nd = Array(c.needle)
            var i = 0
            while i < chars.count {
                if chars[i] == "\u{1B}" { while i < chars.count, chars[i] != "\u{07}" { i += 1 }; i += 1; continue }   // zero-width OSC sequences
                if chars[i] == "\u{07}" { i += 1; continue }
                if chars[i] == "\n" { r += 1; col = 0; i += 1; continue }
                if col == Int(size.columns) { r += 1; col = 0 }
                if hit == nil, chars[i...].starts(with: nd) { if seen == c.nth { hit = (col, r) }; seen += 1 }
                col += 1; i += 1
            }
            row = r + 1
            guard let (hc, hr0) = hit else { out.append((c, nil, nil)); continue }
            let hr = hr0 + base
            hovered = nil; opened = nil
            at(hc, hr); try await Task.sleep(for: .milliseconds(250))
            let h = hovered
            ghostty_surface_mouse_button(s, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_LEFT, cmd)
            ghostty_surface_mouse_button(s, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_LEFT, cmd)
            try await Task.sleep(for: .milliseconds(250))
            out.append((c, h, opened))
            at(Int(size.columns) - 1, Int(size.rows) - 1); try await Task.sleep(for: .milliseconds(200))   // leave the link
        }
        return (Int(size.columns), out)
    }

    static let cases: [Case] = [
        Case(label: "absolute", text: "edited /Users/x/proj/src/Foo.swift now", needle: "/Users", expect: "/Users/x/proj/src/Foo.swift"),
        Case(label: "relative", text: "edited src/Foo.swift now", needle: "src/", expect: "src/Foo.swift"),
        Case(label: "dot-relative", text: "edited ./src/Foo.swift now", needle: "./src", expect: "./src/Foo.swift"),
        Case(label: "parent-relative", text: "see ../docs/PLAN.md for", needle: "../docs", expect: "../docs/PLAN.md"),
        Case(label: "tilde", text: "see ~/work/notes.md for", needle: "~/work", expect: "~/work/notes.md"),
        Case(label: "path:42", text: "at src/Foo.swift:42 here", needle: "src/", expect: "src/Foo.swift:42"),
        Case(label: "path:42:7", text: "at src/Foo.swift:42:7 here", needle: "src/", expect: "src/Foo.swift:42:7"),
        Case(label: "parens", text: "see (src/Foo.swift) ok", needle: "src/", expect: "src/Foo.swift"),
        Case(label: "backticks", text: "see `src/Foo.swift` ok", needle: "src/", expect: "src/Foo.swift"),
        Case(label: "quotes", text: "see \"src/Foo.swift\" ok", needle: "src/", expect: "src/Foo.swift"),
        Case(label: "markdown-link", text: "see [t](src/Foo.swift) ok", needle: "src/", expect: "src/Foo.swift"),
        Case(label: "trailing-period", text: "edited src/Foo.swift.", needle: "src/", expect: "src/Foo.swift."),   // period swallowed: LinkResolver rule 3.2.1 strips it
        Case(label: "trailing-comma", text: "edited src/Foo.swift, then", needle: "src/", expect: "src/Foo.swift"),
        Case(label: "trailing-colon", text: "edited src/Foo.swift: then", needle: "src/", expect: "src/Foo.swift"),
        Case(label: "boxed", text: "│ src/Foo.swift                       │", needle: "src/", expect: "src/Foo.swift"),
        Case(label: "boxed-abs", text: "│ /Users/x/proj/src/Foo.swift         │", needle: "/Users", expect: "/Users/x/proj/src/Foo.swift"),
        Case(label: "diff-a/", text: "--- a/src/Foo.swift", needle: "a/src", expect: "a/src/Foo.swift"),
        Case(label: "diff-+++b/", text: "+++ b/src/Foo.swift", needle: "b/src", expect: "b/src/Foo.swift"),
        Case(label: "spaces", text: "see /Users/x/my proj/Foo.swift ok", needle: "/Users", expect: nil),
        Case(label: "https", text: "go https://example.com/a?b=c ok", needle: "https", expect: "https://example.com/a?b=c"),
        Case(label: "osc8", text: "go \u{1B}]8;;/Users/x/proj/osc.md\u{07}the doc\u{1B}]8;;\u{07} ok", needle: "the doc", expect: "/Users/x/proj/osc.md"),
        Case(label: "bare-name", text: "edited PLAN.md now", needle: "PLAN", expect: nil),
        Case(label: "hard-wrap-first-half", text: "edited /Users/x/proj/very/long/dir/\nnested/Foo.swift now", needle: "/Users", expect: nil),
        Case(label: "hard-wrap-second-half", text: "edited /Users/x/proj/very/long/dir/\nnested/Foo.swift now", needle: "nested", expect: nil),
    ]

    @Test func hundredTwentyColumns() async throws {
        let (cols, rows) = try await run(Self.cases, width: 960)
        report("120", cols, rows)
        for (c, h, o) in rows { if let e = c.expect { #expect(h == e && o == e, "\(c.label): hover=\(h ?? "nil") open=\(o ?? "nil")") } }
    }

    @Test func softWrapAtNarrowWidth() async throws {
        let long = "edited /Users/x/proj/src/some/deeply/nested/directory/structure/Foo.swift now"
        let (cols, rows) = try await run([
            Case(label: "soft-wrap-head", text: long, needle: "/Users", expect: "/Users/x/proj/src/some/deeply/nested/directory/structure/Foo.swift"),
            Case(label: "soft-wrap-tail", text: long, needle: "Foo.swift", expect: "/Users/x/proj/src/some/deeply/nested/directory/structure/Foo.swift"),
        ], width: 330)
        report("narrow", cols, rows)
        #expect(cols < long.count, "pane must be narrower than the text: \(cols) cols")
        for (c, h, o) in rows { if let e = c.expect { #expect(h == e && o == e, "\(c.label): hover=\(h ?? "nil") open=\(o ?? "nil")") } }
    }

    @Test func noHandlerMeansGhosttyIsNotToldWeConsumedIt() async throws {
        let v = TerminalSurfaceView(TerminalLaunch(command: "true", cwd: "/tmp"))
        let bytes = Array("abcdef".utf8CString)   // NUL-terminated here, but len wins
        let ptr = bytes.withUnsafeBufferPointer { $0.baseAddress! }   // test-only: `bytes` outlives every use below
        do {
            let b = (baseAddress: ptr, 0)
            var a = ghostty_action_open_url_s(kind: GHOSTTY_ACTION_OPEN_URL_KIND_TEXT, url: b.baseAddress, len: 0)
            #expect(v.receiveOpenURL(a) == false)
            var got: String?
            v.onOpenLink = { got = $0.raw }
            #expect(v.receiveOpenURL(a) == true)   // empty: consumed and dropped
            a.len = 3
            #expect(v.receiveOpenURL(a))
            try await Task.sleep(for: .milliseconds(200))
            #expect(got == "abc")
        }
    }

    func report(_ tag: String, _ cols: Int, _ rows: [(Case, hover: String?, open: String?)]) {
        for (c, h, o) in rows { print("LINKDETECT \(tag)c(\(cols)) \(c.label): hover=\(h.map { "\"\($0)\"" } ?? "-") open=\(o.map { "\"\($0)\"" } ?? "-")") }
    }
}
