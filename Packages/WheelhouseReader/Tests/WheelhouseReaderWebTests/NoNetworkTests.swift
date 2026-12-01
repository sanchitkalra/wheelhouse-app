import Testing
import AppKit
import WebKit
import Foundation
@testable import WheelhouseReader

// docs/contracts/m6.md R1 / 6.1 / 8: a local TCP listener on 127.0.0.1 counts connections while hostile fixtures run through
// (a) a markdown document and (b) the HTML preview with and without scripts. Assert 0 connections and 0 reads of the sentinel file.
@MainActor @Suite(.serialized) struct NoNetworkTests {
    /// A sentinel file outside every grant: a read through file:// would update its access time.
    final class Sentinel {
        let url: URL
        let before: Date
        init() throws {
            url = FileManager.default.temporaryDirectory.appendingPathComponent("wheelhouse-sentinel-\(UUID().uuidString).txt").resolvingSymlinksInPath()
            try "SENTINEL-secret".write(to: url, atomically: true, encoding: .utf8)
            let old = Date(timeIntervalSince1970: 1_000_000_000)
            var times = [timespec(tv_sec: Int(old.timeIntervalSince1970), tv_nsec: 0), timespec(tv_sec: Int(old.timeIntervalSince1970), tv_nsec: 0)]
            _ = utimensat(AT_FDCWD, url.path, &times, 0)
            before = old
        }
        deinit { try? FileManager.default.removeItem(at: url) }
        var atime: Date { (try? FileManager.default.attributesOfItem(atPath: url.path)).flatMap { _ in
            var st = stat(); return stat(url.path, &st) == 0 ? Date(timeIntervalSince1970: TimeInterval(st.st_atimespec.tv_sec)) : nil } ?? .distantFuture }
        var wasRead: Bool { atime > before }
    }

    @Test func markdownWithHostileRawHTMLMakesNoRequest() async throws {
        guard await WebKitGate.available() else { return }
        let c = try LoopbackCounter(); let s = try Sentinel()
        #expect(c.port != 0)
        let h = ReaderHarness()
        let md = try Fixture2.probe("reader/probe-network.md", port: c.port, sentinel: s.url.path)
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "probe.md", text: md)), "rendered: \(h.got)")
        // raw HTML must stay inert text
        let tags = await h.js("document.querySelectorAll('#app script, #app iframe, #app form, #app link, #app meta, #app [onerror]').length") as? Int
        #expect(tags == 0, "html: false: raw HTML never becomes elements")
        let text = await h.js("document.getElementById('app').textContent") as? String ?? ""
        #expect(text.contains("<script") && text.contains("<iframe") && text.contains("onerror"), "it appears as text")
        let imgs = await h.js("Array.from(document.querySelectorAll('#app img')).map(i => i.src).join(',')") as? String ?? ""
        #expect(!imgs.contains("http"), "a remote markdown image renders the placeholder, not an <img>")
        try await Task.sleep(for: .milliseconds(1500))
        #expect(c.count == 0, "R1: 0 connections, got \(c.count)")
        #expect(!s.wasRead, "0 reads of the sentinel file")
    }
    @Test func readerPageResistsEveryScriptedExfiltrationAttempt() async throws {
        guard await WebKitGate.available() else { return }
        let c = try LoopbackCounter(); let s = try Sentinel()
        let h = ReaderHarness()
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: "# a\n")))
        let u = "http://127.0.0.1:\(c.port)"
        // everything the app-side could do inside the reader page if a bug let content reach it: each must be blocked by CSP / rule list / policy
        let attempts = [
            "fetch('\(u)/fetch').catch(()=>{})",
            "(()=>{const x=new XMLHttpRequest();x.open('GET','\(u)/xhr');try{x.send()}catch(e){}})()",
            "try{new WebSocket('ws://127.0.0.1:\(c.port)/ws')}catch(e){}",
            "try{navigator.sendBeacon('\(u)/beacon','x')}catch(e){}",
            "new Image().src='\(u)/img'",
            "(()=>{const l=document.createElement('link');l.rel='stylesheet';l.href='\(u)/css';document.head.appendChild(l)})()",
            "(()=>{const l=document.createElement('link');l.rel='prefetch';l.href='\(u)/prefetch';document.head.appendChild(l)})()",
            "(()=>{const l=document.createElement('link');l.rel='preconnect';l.href='\(u)';document.head.appendChild(l)})()",
            "(()=>{const sc=document.createElement('script');sc.src='\(u)/script';document.head.appendChild(sc)})()",
            "(()=>{const f=document.createElement('iframe');f.src='\(u)/iframe';document.body.appendChild(f)})()",
            "(()=>{const f=document.createElement('form');f.action='\(u)/form';f.method='post';document.body.appendChild(f);f.submit()})()",
            "(()=>{const m=document.createElement('meta');m.httpEquiv='refresh';m.content='0;url=\(u)/meta';document.head.appendChild(m)})()",
            "(()=>{const st=document.createElement('style');st.textContent='@import url(\(u)/import);body{background:url(\(u)/cssurl)}';document.head.appendChild(st)})()",
            "fetch('file://\(s.url.path)').catch(()=>{})",
            "(()=>{const x=new XMLHttpRequest();x.open('GET','file://\(s.url.path)');try{x.send()}catch(e){}})()",
            "window.open('\(u)/window-open')",
            "document.body.style.backgroundImage=\"url('\(u)/inline-bg')\"",
        ]
        for a in attempts { _ = await h.js(a) }
        try await Task.sleep(for: .milliseconds(2000))
        #expect(c.count == 0, "R1: \(c.count) connection(s) escaped the four layers")
        #expect(!s.wasRead, "the sentinel was read through file://")
    }
    @Test(arguments: [false, true])
    func htmlPreviewMakesNoRequest(withScripts: Bool) async throws {
        guard await WebKitGate.available() else { return }
        let c = try LoopbackCounter(); let s = try Sentinel(); let tmp = try WebTemp()
        var page = try Fixture2.probe("reader/probe-network.html", port: c.port, sentinel: s.url.path)
        if !withScripts {
            page = page.replacingOccurrences(of: #"<script[\s\S]*?</script>"#, with: "", options: .regularExpression)
        }
        let path = try tmp.write("probe.html", page)
        let g = FileGrants()
        let ctl = HTMLPreviewController(grants: g)
        ctl.apply(ReaderTheme.make(.dark))
        ctl.show(token: g.grant(canonicalPath: path))
        let loaded = await until(10) { ctl.webView.url != nil && !ctl.webView.isLoading }
        #expect(loaded)
        try await Task.sleep(for: .milliseconds(2500))
        #expect(c.count == 0, "R1 (scripts \(withScripts)): \(c.count) connection(s)")
        #expect(!s.wasRead)
        #expect(ctl.webView.url?.scheme == "wheelhouse-html", "meta refresh and form submit never navigated away: \(String(describing: ctl.webView.url))")
    }
    @Test func neitherViewReadsFileURLs() async throws {
        guard await WebKitGate.available() else { return }
        let s = try Sentinel(); let tmp = try WebTemp(); let g = FileGrants()
        let path = try tmp.write("f.html", "<html><body><img src='file://\(s.url.path)'><link rel=stylesheet href='file://\(s.url.path)'><iframe src='file://\(s.url.path)'></iframe></body></html>")
        let ctl = HTMLPreviewController(grants: g)
        ctl.show(token: g.grant(canonicalPath: path))
        _ = await until(10) { ctl.webView.url != nil && !ctl.webView.isLoading }
        try await Task.sleep(for: .milliseconds(1500))
        #expect(!s.wasRead)
    }
    @Test func theLoopbackCounterActuallyCounts() async throws {
        // control: without it a broken listener would make every test above pass vacuously
        let c = try LoopbackCounter()
        #expect(c.port != 0)
        let conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: c.port)!, using: .tcp)
        conn.start(queue: .global())
        let ok = await until(5) { c.count >= 1 }
        conn.cancel()
        #expect(ok, "the listener must see a real connection attempt")
    }
}
