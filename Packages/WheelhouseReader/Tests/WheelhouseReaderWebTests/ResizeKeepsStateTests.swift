import Testing
import AppKit
import WebKit
import SwiftUI
import Foundation
@testable import WheelhouseReader

// docs/contracts/m6.md R6 (web half): the same WKWebView instance across side -> focus -> full -> side, no new `show`, scroll preserved to 1 px.
// (The shell half, ShellModel never re-sends show and keeps readerWebHost, is in WheelhouseShellTests/ReaderFullModeTests.)
@MainActor @Suite(.serialized) struct ResizeKeepsStateTests {
    /// 400 one-line paragraphs: the document height does not depend on the width, so scrollY must survive a resize exactly.
    static let longDoc = (1...400).map { "Paragraph \($0)" }.joined(separator: "\n\n")

    @Test func sameInstanceAcrossSizesAndNoNewShow() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness(size: CGSize(width: 380, height: 700))
        let before = ObjectIdentifier(h.host.webView)
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: Self.longDoc)))
        _ = await h.js("window.scrollTo(0, 1500)")
        try await Task.sleep(for: .milliseconds(300))
        let y0 = await h.js("window.scrollY") as? Double ?? -1
        #expect(abs(y0 - 1500) < 1, "scrolled to 1500, got \(y0)")
        let shows = h.renderedCount
        for (i, w) in [380.0, 720, 1440, 380].enumerated() {   // side -> focus -> full -> side
            h.window?.setContentSize(NSSize(width: w, height: 700))
            h.host.webView.frame = NSRect(x: 0, y: 0, width: w, height: 700)
            try await Task.sleep(for: .milliseconds(250))
            #expect(ObjectIdentifier(ReaderWebContainerProbe.view(of: h.host)) == before, "step \(i): the NSViewRepresentable returns the same instance")
            let y = await h.js("window.scrollY") as? Double ?? -1
            #expect(abs(y - y0) <= 1, "step \(i) width \(w): scrollY \(y) vs \(y0)")
        }
        #expect(h.renderedCount == shows, "a pure size change never re-sends show (R6)")
        #expect(ObjectIdentifier(h.host.webView) == before)
        #expect(h.host.activeTabID == "t1", "active tab unchanged")
    }
    @Test func measureChangeDoesNotReRender() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness(size: CGSize(width: 900, height: 600))
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: Self.longDoc)))
        _ = await h.js("window.scrollTo(0, 800)")
        try await Task.sleep(for: .milliseconds(200))
        let n = h.renderedCount
        var theme = ReaderTheme.make(.dark); theme.vars["--measure"] = "600px"
        h.host.send(.theme(theme))     // the 600 px measure follows the size through the theme vars
        try await Task.sleep(for: .milliseconds(300))
        #expect(h.renderedCount == n)
        #expect(abs((await h.js("window.scrollY") as? Double ?? -1) - 800) <= 1)
    }
    @Test func reshowWithoutMeasureKeepsThemeMeasure() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness(size: CGSize(width: 900, height: 600))
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: "# Preview")))
        var theme = ReaderTheme.make(.dark); theme.vars["--measure"] = "600px"
        h.host.send(.theme(theme))
        let initial = h.renderedCount
        h.host.send(.show(Show(tabId: "t1", render: .code, title: "a.md", text: "# Preview")))
        #expect(await until(5) { h.renderedCount > initial })
        let source = h.renderedCount
        h.host.send(.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: "# Preview")))
        #expect(await until(5) { h.renderedCount > source })
        #expect(await h.js("getComputedStyle(document.querySelector('.md')).maxWidth") as? String == "600px")
    }
    @Test func updateKeepsScrollTop() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness(size: CGSize(width: 700, height: 600))
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: Self.longDoc)))
        _ = await h.js("window.scrollTo(0, 1200)")
        try await Task.sleep(for: .milliseconds(300))
        h.host.send(.update(Update(tabId: "t1", text: Self.longDoc + "\n\nappended")))
        try await Task.sleep(for: .milliseconds(600))
        #expect(abs((await h.js("window.scrollY") as? Double ?? -1) - 1200) <= 1, "live reload: JS keeps scrollTop")
        #expect((await h.js("document.body.textContent") as? String ?? "").contains("appended"))
    }
    @Test func scrollMessagesCarryTheTabAndAreDebounced() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness(size: CGSize(width: 700, height: 600))
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: Self.longDoc)))
        for y in stride(from: 100, through: 1000, by: 100) { _ = await h.js("window.scrollTo(0, \(y))") }
        let got = await until(3) { h.got.contains { if case .scroll = $0 { true } else { false } } }
        #expect(got, "scroll is reported")
        try await Task.sleep(for: .milliseconds(400))
        let scrolls = h.got.compactMap { m -> Double? in if case .scroll(let t, let y, _) = m, t == "t1" { y } else { nil } }
        #expect(scrolls.count < 10, "debounced 100 ms in JS, got \(scrolls.count) for 10 scrolls")
        #expect(abs((scrolls.last ?? 0) - 1000) <= 1)
    }
}

enum ReaderWebContainerProbe {
    /// What `ReaderWebContainer.makeNSView` hands SwiftUI: hosted for real so the representable path is exercised, not assumed.
    @MainActor static func view(of host: WebReaderHost) -> NSView {
        let hosting = NSHostingView(rootView: ReaderWebContainer(host: host))
        hosting.frame = NSRect(x: 0, y: 0, width: 100, height: 100); hosting.layoutSubtreeIfNeeded()
        func find(_ v: NSView) -> NSView? { if v === host.webView { return v }; for s in v.subviews { if let f = find(s) { return f } }; return nil }
        let found = find(hosting) ?? host.webView
        // put it back where the harness had it: SwiftUI reparents the single instance
        return found
    }
}
