import Testing
import AppKit
import WebKit
import Foundation
import WheelhouseUI
@testable import WheelhouseReader

// docs/contracts/m6.md 6.2 / 6.4: the page's prefers-color-scheme follows the READER theme (the Wheelhouse theme), not the OS, and flips live without a reload.
@MainActor @Suite(.serialized) struct HTMLPreviewAppearanceTests {
    static let darkPage = "rgb(20, 19, 15)", lightPage = "rgb(246, 244, 239)"   // --page in banner-clock-like.html
    func withOSAppearance<T>(_ name: NSAppearance.Name, _ body: () async throws -> T) async rethrows -> T {
        _ = NSApplication.shared
        let old = NSApp.appearance
        NSApp.appearance = NSAppearance(named: name)
        defer { NSApp.appearance = old }
        return try await body()
    }
    func loadBanner(_ theme: Theme) async throws -> (HTMLPreviewController, WebTemp) {
        let tmp = try WebTemp(), g = FileGrants()
        let path = try tmp.write("banner.html", try Fixture2.text("reader/banner-clock-like.html"))
        let ctl = HTMLPreviewController(grants: g)
        ctl.apply(ReaderTheme.make(theme))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        ctl.webView.frame = NSRect(x: 0, y: 0, width: 1200, height: 800); win.contentView = ctl.webView; win.orderFrontRegardless()
        ctl.show(token: g.grant(canonicalPath: path))
        _ = await until(10) { ctl.webView.url != nil && !ctl.webView.isLoading }
        try await Task.sleep(for: .milliseconds(400))
        return (ctl, tmp)
    }
    func dark(_ w: WKWebView) async -> Bool? { try? await w.evaluateJavaScript("matchMedia('(prefers-color-scheme: dark)').matches") as? Bool }
    func bg(_ w: WKWebView) async -> String? { try? await w.evaluateJavaScript("getComputedStyle(document.body).backgroundColor") as? String }

    @Test func osLightReaderDark() async throws {
        guard await WebKitGate.available() else { return }
        try await withOSAppearance(.aqua) {
            let (ctl, _) = try await loadBanner(.dark)
            #expect(await dark(ctl.webView) == true, "matchMedia dark follows the reader theme, not the OS")
            #expect(await bg(ctl.webView) == Self.darkPage)
            _ = try await ctl.webView.evaluateJavaScript("window.__noReload = 42")
            ctl.apply(ReaderTheme.make(.light))   // live theme change
            #expect(await dark(ctl.webView) == false, "flips on a live theme change")
            #expect(await bg(ctl.webView) == Self.lightPage)
            #expect(try await ctl.webView.evaluateJavaScript("window.__noReload") as? Int == 42, "no reload")
            ctl.apply(ReaderTheme.make(.dark))
            #expect(await dark(ctl.webView) == true)
            #expect(await bg(ctl.webView) == Self.darkPage)
        }
    }
    @Test func osDarkReaderLight() async throws {
        guard await WebKitGate.available() else { return }
        try await withOSAppearance(.darkAqua) {
            let (ctl, _) = try await loadBanner(.light)
            #expect(await dark(ctl.webView) == false, "reverse case")
            #expect(await bg(ctl.webView) == Self.lightPage)
            ctl.apply(ReaderTheme.make(.dark))
            #expect(await dark(ctl.webView) == true)
            #expect(await bg(ctl.webView) == Self.darkPage)
        }
    }
    @Test func bannerClockLikePageIsCentredAtItsMaxWidth() async throws {
        guard await WebKitGate.available() else { return }
        let (ctl, _) = try await loadBanner(.dark)
        let w = try await ctl.webView.evaluateJavaScript("document.querySelector('main').getBoundingClientRect().width") as? Double ?? 0
        let left = try await ctl.webView.evaluateJavaScript("document.querySelector('main').getBoundingClientRect().left") as? Double ?? -1
        let vw = try await ctl.webView.evaluateJavaScript("document.documentElement.clientWidth") as? Double ?? 0
        #expect(abs(w - 1032) < 2 || abs(w - 1080) < 2, "the page's own max-width (1080 px; 24 px body padding either side) is respected: \(w)")
        #expect(abs(left - (vw - w) / 2) < 2, "centred by the page, the reader adds no measure to HTML: left \(left) vw \(vw) w \(w)")
    }
    @Test func markdownContentUsesTheThemeVars() async throws {
        guard await WebKitGate.available() else { return }
        try await withOSAppearance(.aqua) {
            for theme in [Theme.dark, .light] {
                let h = ReaderHarness(theme: theme)
                #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: "# T\n\nbody\n")))
                let want = cssRGB(ReaderTheme.make(theme).vars["--bg"] ?? "")
                #expect(want != nil, "--bg must be a #rrggbb token for this check: \(String(describing: ReaderTheme.make(theme).vars["--bg"]))")
                #expect(await h.js("getComputedStyle(document.body).backgroundColor") as? String == want)
                #expect(await h.js("matchMedia('(prefers-color-scheme: dark)').matches") as? Bool == (theme == .dark), "markdown too")
            }
        }
    }
    @Test func readerThemeChangeIsLiveForTheReaderView() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness(theme: .dark)
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: "# T\n")))
        _ = await h.js("window.__noReload = 7")
        h.host.send(.theme(ReaderTheme.make(.light)))
        let flipped = await until { true }
        _ = flipped
        try await Task.sleep(for: .milliseconds(300))
        #expect(await h.js("matchMedia('(prefers-color-scheme: dark)').matches") as? Bool == false)
        #expect(await h.js("getComputedStyle(document.body).backgroundColor") as? String == cssRGB(ReaderTheme.make(.light).vars["--bg"] ?? ""))
        #expect(await h.js("window.__noReload") as? Int == 7, "no reload on theme change")
        #expect(h.renderedCount == 1, "and no re-render")
    }
}
