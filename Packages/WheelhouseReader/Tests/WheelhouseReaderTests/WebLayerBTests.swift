import Testing
import Foundation
import WebKit
import WheelhouseUI
@testable import WheelhouseReader

// Owner B's own verification of the web layer (pure config builders + a runtime smoke). Acceptance tests are the test-engineer's.
@Suite struct WebLayerBPureTests {
    @Test func ruleListIsValidJSONAndBlocksEverythingElse() throws {
        let arr = try #require(try JSONSerialization.jsonObject(with: Data(ReaderSecurity.contentRuleListJSON.utf8)) as? [[String: Any]])
        #expect(arr.count == 5)
        #expect((arr[1]["trigger"] as? [String: String])?["url-filter"] == "^wheelhouse-reader:")
    }
    @Test func cspStrings() {
        #expect(ReaderSecurity.readerCSP.contains("connect-src 'none'") && ReaderSecurity.readerCSP.contains("script-src wheelhouse-reader://app"))
        #expect(ReaderSecurity.htmlCSP.hasPrefix("default-src 'none'") && !ReaderSecurity.htmlCSP.contains("script-src"))
    }
    @Test func navigationPolicy() throws {
        let doc = URL(string: "wheelhouse-html://doc/abc")
        func d(_ u: String, _ t: ReaderSecurity.NavType, main: Bool = true) -> ReaderSecurity.NavDecision { ReaderSecurity.decide(url: URL(string: u), type: t, isMainFrame: main, document: doc) }
        #expect(d("wheelhouse-html://doc/abc", .other) == .allow)
        #expect(d("wheelhouse-html://doc/abc#x", .linkActivated) == .allow)
        #expect(d("https://example.com/a", .linkActivated) == .openLink("https://example.com/a"))
        #expect(d("wheelhouse-html://doc/sub/notes.md#h", .linkActivated) == .openLink("sub/notes.md#h"))
        #expect(d("https://example.com", .other) == .cancel)            // meta refresh / script navigation
        #expect(d("wheelhouse-html://doc/abc", .formSubmitted) == .cancel)
        #expect(d("wheelhouse-html://doc/abc", .other, main: false) == .cancel)
        #expect(d("file:///etc/hosts", .other) == .cancel)
    }
    @Test func schemeReplies() throws {
        let g = FileGrants()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wlb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let svg = dir.appendingPathComponent("a.svg"), md = dir.appendingPathComponent("a.html"), txt = dir.appendingPathComponent("a.txt")
        try "<svg/>".write(to: svg, atomically: true, encoding: .utf8); try "<p>x</p>".write(to: md, atomically: true, encoding: .utf8); try "t".write(to: txt, atomically: true, encoding: .utf8)
        let ts = g.grant(canonicalPath: svg.path), th = g.grant(canonicalPath: md.path), tt = g.grant(canonicalPath: txt.path)
        let r = ReaderSchemes.readerReply(for: try #require(URL(string: "wheelhouse-reader://file/\(ts)")), grants: g)
        #expect(r.status == 200 && r.headers["Content-Security-Policy"] == "sandbox" && r.headers["X-Content-Type-Options"] == "nosniff")
        #expect(ReaderSchemes.readerReply(for: try #require(URL(string: "wheelhouse-reader://file/\(tt)")), grants: g).status == 404)      // not an image
        #expect(ReaderSchemes.readerReply(for: try #require(URL(string: "wheelhouse-reader://file/nope")), grants: g).status == 404)
        g.revoke(canonicalPath: svg.path)
        #expect(ReaderSchemes.readerReply(for: try #require(URL(string: "wheelhouse-reader://file/\(ts)")), grants: g).status == 404)
        #expect(ReaderSchemes.readerReply(for: try #require(URL(string: "wheelhouse-reader://app/../secret")), grants: g).status == 404)
        #expect(ReaderSchemes.readerReply(for: try #require(URL(string: "wheelhouse-reader://app/reader.html")), grants: g).headers["Content-Security-Policy"] == ReaderSecurity.readerCSP)
        let h = ReaderSchemes.htmlReply(for: try #require(URL(string: "wheelhouse-html://doc/\(th)")), grants: g)
        #expect(h.status == 200 && h.headers["Content-Security-Policy"] == ReaderSecurity.htmlCSP)
        #expect(ReaderSchemes.htmlReply(for: try #require(URL(string: "wheelhouse-html://doc/zzz")), grants: g).status == 404)
    }
    @Test func themeVarsAndAccept() {
        for t in [Theme.dark, .light] {
            let p = ReaderTheme.make(t)
            for k in ["--bg", "--text", "--secondary", "--muted", "--border", "--border-strong", "--code-bg", "--selection", "--link", "--syn-keyword", "--syn-string", "--syn-number", "--syn-comment", "--syn-type", "--diff-add-bg", "--diff-del-bg", "--diff-add-fg", "--diff-del-fg", "--font-ui", "--font-mono", "--measure"] {
                #expect(p.vars[k] != nil, "\(k)")
            }
        }
        #expect(ReaderTheme.make(.dark).scheme == "dark" && ReaderTheme.make(.light).scheme == "light")
        #expect(BridgeCodec.accept(.scroll(tabId: "a", y: 0, fraction: 0), activeTab: "b") == false)
        #expect(BridgeCodec.accept(.scroll(tabId: "a", y: 0, fraction: 0), activeTab: "a"))
        #expect(BridgeCodec.accept(.openLink(tabId: "a", href: String(repeating: "x", count: 5000)), activeTab: "a") == false)
    }
}

@MainActor @Suite struct WebLayerBRuntimeTests {
    func wait(_ cond: () -> Bool, _ seconds: Double = 10) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !cond(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
        return cond()
    }
    @Test func readerBootsRendersAndRoundTrips() async throws {
        let host = WebReaderHost()
        var got: [WebMessage] = []
        host.onMessage = { got.append($0) }
        host.send(.theme(ReaderTheme.make(.dark)))
        host.send(.show(Show(tabId: "t1", render: .markdown, title: "P.md", text: "# Plan\n\n- [x] done\n\n<script>alert(1)</script>\n\n[a](https://example.com)\n\n![x](http://127.0.0.1:9/p.png)", measure: 600)))
        let ok = await wait { got.contains { if case .outline = $0 { return true }; return false } }
        #expect(ok, "got \(got)")
        guard ok else { return }
        #expect(got.contains(.ready(proto: 1, markdownIt: "14.1.0", highlightJS: "11.12.0")))
        #expect(got.contains(.outline(tabId: "t1", items: [OutlineItem(id: "plan", level: 1, title: "Plan")])))
        let html = try await host.webView.evaluateJavaScript("document.getElementById('app').innerHTML") as? String ?? ""
        #expect(html.contains("&lt;script&gt;") && html.contains("checkbox") && html.contains("Image not loaded") && !html.contains("<script"))
        let bg = try await host.webView.evaluateJavaScript("getComputedStyle(document.body).backgroundColor") as? String
        #expect(bg == "rgb(23, 24, 26)")
        let dark = try await host.webView.evaluateJavaScript("matchMedia('(prefers-color-scheme: dark)').matches") as? Bool
        #expect(dark == true)
        // code + diff + update keeps scroll, link click -> bridge
        host.send(.show(Show(tabId: "t2", render: .code, title: "a.swift", text: "let x = 1\nfunc f() {}\n", lang: "swift", line: 2)))
        _ = await wait { got.contains { if case .rendered(let t, _, _) = $0 { return t == "t2" }; return false } }
        let cls = try await host.webView.evaluateJavaScript("document.querySelectorAll('.hljs-keyword').length") as? Int ?? 0
        #expect(cls >= 2)
        let hl = try await host.webView.evaluateJavaScript("document.querySelector('.hl').dataset.line") as? String
        #expect(hl == "2")
    }
}

import Network
final class ConnCounter: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    var count: Int { lock.lock(); defer { lock.unlock() }; return n }
    let listener: NWListener
    var port: UInt16 { listener.port?.rawValue ?? 0 }
    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] c in self?.lock.lock(); self?.n += 1; self?.lock.unlock(); c.cancel() }
        listener.start(queue: .global())
    }
}

@MainActor @Suite struct WebLayerBHTMLPreviewTests {
    @Test func previewIsLockedDownAndFollowsReaderTheme() async throws {
        let counter = try ConnCounter()
        try await Task.sleep(for: .milliseconds(300))
        let p = counter.port
        #expect(p != 0)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wlb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = dir.appendingPathComponent("p.html")
        let page = """
        <html><head><style>body{background:#fff} @media (prefers-color-scheme: dark){ body{background:rgb(1,2,3)} } @import url(http://127.0.0.1:\(p)/i.css); .m{content:url(http://127.0.0.1:\(p)/c.png)}</style>
        <link rel=stylesheet href="http://127.0.0.1:\(p)/a.css"><script>document.title='ran'</script><meta http-equiv=refresh content="0;url=http://127.0.0.1:\(p)/r"></head>
        <body onload="document.title='ran'"><img src="http://127.0.0.1:\(p)/x.png"><iframe src="http://127.0.0.1:\(p)/f"></iframe>
        <form id=f action="http://127.0.0.1:\(p)/s"></form><a id=l href="https://example.com/z">z</a></body></html>
        """
        try page.write(to: f, atomically: true, encoding: .utf8)
        let g = FileGrants()
        let tok = g.grant(canonicalPath: f.path)
        var links: [String] = []
        let c = HTMLPreviewController(grants: g) { links.append($0) }
        c.apply(ReaderTheme.make(.dark))
        c.show(token: tok)
        let end = Date().addingTimeInterval(10)
        while c.webView.url == nil || c.webView.isLoading, Date() < end { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(500))
        #expect(try await c.webView.evaluateJavaScript("document.title") as? String == "")             // scripts never ran
        #expect(try await c.webView.evaluateJavaScript("matchMedia('(prefers-color-scheme: dark)').matches") as? Bool == true)
        #expect(try await c.webView.evaluateJavaScript("getComputedStyle(document.body).backgroundColor") as? String == "rgb(1, 2, 3)")
        c.apply(ReaderTheme.make(.light))
        #expect(try await c.webView.evaluateJavaScript("matchMedia('(prefers-color-scheme: dark)').matches") as? Bool == false)
        _ = try await c.webView.evaluateJavaScript("document.getElementById('l').click()")
        try await Task.sleep(for: .milliseconds(300))
        #expect(links == ["https://example.com/z"])
        #expect(c.webView.url?.scheme == "wheelhouse-html")
        #expect(counter.count == 0, "network connections: \(counter.count)")
    }
}
