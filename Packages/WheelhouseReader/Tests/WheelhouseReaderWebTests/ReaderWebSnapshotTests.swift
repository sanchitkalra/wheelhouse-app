import Testing
import AppKit
import WebKit
import Foundation
import WheelhouseCore
import WheelhouseUI
@testable import WheelhouseReader

// docs/contracts/m6.md 8 "Snapshots": web content via WKWebView.takeSnapshot (the chrome frames are WheelhouseShellTests/ReaderSnapshotTests).
// Each asserts png.count > 10_000 and writes into WheelhouseSnapshot.outputDirectory(). Judged by the ui-polisher against the tokens.
@MainActor @Suite(.serialized) struct ReaderWebSnapshotTests {
    func settle() async { try? await Task.sleep(for: .milliseconds(700)) }
    func snap(_ h: ReaderHarness, _ name: String) async throws {
        await settle()
        let n = try await WebSnapshot.save(h.host.webView, name)
        #expect(n > 10_000, "\(name): \(n) bytes")
    }
    @Test(arguments: [(Theme.dark, "dark"), (Theme.light, "light")])
    func markdown(theme: Theme, name: String) async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness(theme: theme, size: CGSize(width: 700, height: 900))
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "PLAN.md", text: try Fixture2.text("reader/plan-500.md"), measure: 600)))
        try await snap(h, "reader-web-markdown-\(name).png")
    }
    @Test func codeDark() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness(theme: .dark, size: CGSize(width: 700, height: 600))
        #expect(await h.show(Show(tabId: "t1", render: .code, title: "Foo.swift", text: try Fixture2.text("reader/code-sample.swift"), lang: "swift", line: 6)))
        try await snap(h, "reader-code-dark.png")
    }
    @Test(arguments: [(Theme.dark, "dark"), (Theme.light, "light")])
    func diff(theme: Theme, name: String) async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness(theme: theme, size: CGSize(width: 700, height: 600))
        let d = UnifiedDiff.parse(try Fixture2.text("reader/diff-modified.patch"), path: "/w/Foo.swift", baseLabel: "main")
        #expect(await h.show(Show(tabId: "t1", render: .diff, title: "Foo.swift", diff: d)))
        try await snap(h, "reader-diff-\(name).png")
    }
    @Test func imageDark() async throws {
        guard await WebKitGate.available() else { return }
        let tmp = try WebTemp(), g = FileGrants()
        let t = g.grant(canonicalPath: try tmp.write("pixel.png", try Fixture2.data("reader/images/pixel.png")))
        let h = ReaderHarness(grants: g, theme: .dark, size: CGSize(width: 700, height: 500))
        #expect(await h.show(Show(tabId: "t1", render: .image, title: "pixel.png", assetURL: "wheelhouse-reader://file/\(t)")))
        try await snap(h, "reader-image-dark.png")
    }
    @Test(arguments: [(Theme.dark, "dark"), (Theme.light, "light")])
    func htmlBannerClock(theme: Theme, name: String) async throws {
        guard await WebKitGate.available() else { return }
        let tmp = try WebTemp(), g = FileGrants()
        let path = try tmp.write("banner.html", try Fixture2.text("reader/banner-clock-like.html"))
        let ctl = HTMLPreviewController(grants: g)
        ctl.apply(ReaderTheme.make(theme))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        ctl.webView.frame = NSRect(x: 0, y: 0, width: 1440, height: 900); win.contentView = ctl.webView; win.orderFrontRegardless()
        ctl.show(token: g.grant(canonicalPath: path))
        _ = await until(10) { ctl.webView.url != nil && !ctl.webView.isLoading }
        await settle()
        let bg = try await ctl.webView.evaluateJavaScript("getComputedStyle(document.body).backgroundColor") as? String
        #expect(bg == (theme == .dark ? HTMLPreviewAppearanceTests.darkPage : HTMLPreviewAppearanceTests.lightPage), "the fixture shows the \(name) palette")
        let w = try await ctl.webView.evaluateJavaScript("document.querySelector('main').getBoundingClientRect().width") as? Double ?? 0
        let l = try await ctl.webView.evaluateJavaScript("document.querySelector('main').getBoundingClientRect().left") as? Double ?? 0
        #expect(abs(w - 1080) < 1 && abs(l - 180) < 1, "centred at its 1080 px max-width in a 1440 px window: width \(w) left \(l)")
        let n = try await WebSnapshot.save(ctl.webView, "reader-html-banner-clock-\(name).png")
        #expect(n > 10_000)
        win.orderOut(nil)
    }
    @Test func htmlWithScriptRendersLockedDown() async throws {
        guard await WebKitGate.available() else { return }
        let tmp = try WebTemp(), g = FileGrants()
        let path = try tmp.write("s.html", "<html><head><style>body{font:16px sans-serif;padding:24px}</style><script src='https://cdn.example.com/x.js'></script></head><body><h1>Has a script</h1><p>It renders; the notice bar is SwiftUI.</p><script>document.title='ran'</script></body></html>")
        let ctl = HTMLPreviewController(grants: g)
        ctl.apply(ReaderTheme.make(.dark))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        ctl.webView.frame = NSRect(x: 0, y: 0, width: 700, height: 500); win.contentView = ctl.webView; win.orderFrontRegardless()
        ctl.show(token: g.grant(canonicalPath: path))
        _ = await until(10) { ctl.webView.url != nil && !ctl.webView.isLoading }
        await settle()
        #expect(try await ctl.webView.evaluateJavaScript("document.title") as? String != "ran")
        #expect(try await WebSnapshot.save(ctl.webView, "reader-html-notice-dark-page.png") > 10_000)
        win.orderOut(nil)
    }
}
