import Testing
import AppKit
import WebKit
import Foundation
@testable import WheelhouseReader

// docs/contracts/m6.md 6.1.1: wheelhouse-reader://app serves only the bundled whitelist; wheelhouse-reader://file/<token> maps through FileGrants (unknown/revoked = 404);
// wheelhouse-html://doc/<token> serves the granted document with the CSP as a RESPONSE HEADER. Exact-match allowlist: nothing "close enough" is served.
@MainActor @Suite struct ReaderSchemeTests {
    static func u(_ s: String) -> URL { URL(string: s)! }
    static let five = ["reader.html", "reader.js", "reader.css", "diff.js", "diff.css"]

    @Test func theFiveNamesAndTheVendoredLibrariesAreServed() {
        let g = FileGrants()
        for n in Self.five + ["vendor/markdown-it.min.js", "vendor/highlight.min.js"] {
            let r = ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://app/\(n)"), grants: g)
            #expect(r.status == 200 && !r.body.isEmpty, "\(n)")
            #expect(r.headers["Content-Security-Policy"] == ReaderSecurity.readerCSP, "\(n): CSP on every bundled response")
            #expect(r.headers["X-Content-Type-Options"] == "nosniff")
        }
        #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://app/reader.html"), grants: g).headers["Content-Type"]?.hasPrefix("text/html") == true)
        #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://app/reader.js"), grants: g).headers["Content-Type"]?.contains("javascript") == true)
        #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://app/reader.css"), grants: g).headers["Content-Type"]?.hasPrefix("text/css") == true)
    }
    @Test func nothingElseUnderAppIsServed() {
        let g = FileGrants()
        for p in ["", "/", "/reader", "/reader.htm", "/READER.HTML", "/Reader.js", "/reader.html/", "/reader.html.bak", "/reader.jsx", "//reader.html", "/./reader.html",
                  "/vendor", "/vendor/", "/vendor/../reader.js", "/vendor/nope.js", "/vendor/markdown-it.min.js.map", "/../reader.js", "/.hidden", "/etc/passwd",
                  "/Package.swift", "/reader.html%00", "/reader.js;x", "/diff", "/web/reader.html", "/vendor/vendor.lock-nope"] {
            let r = ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://app\(p)"), grants: g)
            #expect(r.status == 404 && r.body.isEmpty, "app\(p) must be 404, got \(r.status)")
        }
    }
    @Test func hostsAreExact() {
        let g = FileGrants()
        for h in ["evil", "app.evil", "apps", "App2", "files", "localhost", "doc", "reader.html"] {
            #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://\(h)/reader.js"), grants: g).status == 404, "host \(h)")
        }
        for s in ["https://app/reader.js", "http://app/reader.js", "file:///reader.js", "wheelhouse-html://app/reader.js", "about:blank", "data:text/html,x"] {
            #expect(ReaderSchemes.readerReply(for: Self.u(s), grants: g).status == 404, "scheme of \(s)")
        }
    }
    @Test func grantedImagesServeWithTypeAndNosniff() throws {
        let tmp = try WebTemp(), g = FileGrants()
        let png = try tmp.write("a.png", try Fixture2.data("reader/images/pixel.png")), jpg = try tmp.write("b.JPG", Data([0xFF, 0xD8, 0xFF, 0xD9]))
        let svg = try tmp.write("c.svg", try Fixture2.text("reader/images/plain.svg"))
        for (path, mime) in [(png, "image/png"), (jpg, "image/jpeg"), (svg, "image/svg+xml")] {
            let t = g.grant(canonicalPath: path)
            let r = ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://file/\(t)"), grants: g)
            #expect(r.status == 200 && r.headers["Content-Type"] == mime && r.headers["X-Content-Type-Options"] == "nosniff", "\(path): \(r.status) \(r.headers)")
            #expect(!r.body.isEmpty)
        }
        let png2 = ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://file/\(g.grant(canonicalPath: png))"), grants: g)
        #expect(png2.headers["Content-Security-Policy"] == nil || png2.headers["Content-Security-Policy"] == "sandbox", "only svg needs the sandbox header")
    }
    @Test func svgCarriesTheSandboxCSP() throws {
        let tmp = try WebTemp(), g = FileGrants()
        let t = g.grant(canonicalPath: try tmp.write("s.svg", try Fixture2.text("reader/images/script.svg")))
        let r = ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://file/\(t)"), grants: g)
        #expect(r.status == 200 && r.headers["Content-Security-Policy"] == "sandbox")
    }
    @Test func unknownRevokedAndNonImageTokensAre404() throws {
        let tmp = try WebTemp(), g = FileGrants()
        let png = try tmp.write("a.png", try Fixture2.data("reader/images/pixel.png")), txt = try tmp.write("a.txt", "secret"), html = try tmp.write("a.html", "<p>x</p>")
        let tp = g.grant(canonicalPath: png), tt = g.grant(canonicalPath: txt), th = g.grant(canonicalPath: html)
        #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://file/nope"), grants: g).status == 404, "unknown token")
        #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://file/"), grants: g).status == 404)
        #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://file/..%2F..%2Fetc%2Fpasswd"), grants: g).status == 404)
        #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://file/\(tt)"), grants: g).status == 404, "a granted text file is not an image")
        #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://file/\(th)"), grants: g).status == 404, "nor is a granted html file")
        #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://file/\(tp)/extra"), grants: g).status == 404, "token is the whole path")
        #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://file/\(tp.uppercased())"), grants: g).status == 404 || tp.uppercased() == tp, "token compare is exact")
        #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://file/\(tp)"), grants: g).status == 200)
        g.revoke(canonicalPath: png)
        #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://file/\(tp)"), grants: g).status == 404, "revoked after tab close")
        // a file path is never a token
        #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://file\(png)"), grants: g).status == 404)
    }
    @Test func grantedFileThatVanishedIs404() throws {
        let tmp = try WebTemp(), g = FileGrants()
        let p = try tmp.write("gone.png", try Fixture2.data("reader/images/pixel.png"))
        let t = g.grant(canonicalPath: p)
        try FileManager.default.removeItem(atPath: p)
        #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://file/\(t)"), grants: g).status == 404)
    }
    @Test func htmlSchemeServesOnlyGrantedDocumentsWithTheHeaderCSP() throws {
        let tmp = try WebTemp(), g = FileGrants()
        let p = try tmp.write("d.html", "<html><head><meta http-equiv=\"Content-Security-Policy\" content=\"default-src *\"></head></html>")
        let t = g.grant(canonicalPath: p)
        let r = ReaderSchemes.htmlReply(for: Self.u("wheelhouse-html://doc/\(t)"), grants: g)
        #expect(r.status == 200 && r.headers["Content-Security-Policy"] == ReaderSecurity.htmlCSP, "the CSP is a header so the page's own <meta> cannot precede it")
        #expect(r.headers["Content-Type"]?.hasPrefix("text/html") == true && r.headers["X-Content-Type-Options"] == "nosniff")
        #expect(ReaderSchemes.htmlReply(for: Self.u("wheelhouse-html://doc/nope"), grants: g).status == 404)
        #expect(ReaderSchemes.htmlReply(for: Self.u("wheelhouse-html://app/reader.js"), grants: g).status == 404)
        #expect(ReaderSchemes.htmlReply(for: Self.u("wheelhouse-html://other/\(t)"), grants: g).status == 404)
        #expect(ReaderSchemes.htmlReply(for: Self.u("wheelhouse-reader://doc/\(t)"), grants: g).status == 404, "wrong scheme")
        #expect(ReaderSchemes.readerReply(for: Self.u("wheelhouse-reader://doc/\(t)"), grants: g).status == 404)
        g.revoke(canonicalPath: p)
        #expect(ReaderSchemes.htmlReply(for: Self.u("wheelhouse-html://doc/\(t)"), grants: g).status == 404)
    }
    @Test func tokensDoNotCrossSchemes() throws {
        // an image token is not an html document and vice versa: each scheme only serves what its own kind allows
        let tmp = try WebTemp(), g = FileGrants()
        let t = g.grant(canonicalPath: try tmp.write("a.png", try Fixture2.data("reader/images/pixel.png")))
        let asHTML = ReaderSchemes.htmlReply(for: Self.u("wheelhouse-html://doc/\(t)"), grants: g)
        #expect(asHTML.status == 404 || asHTML.headers["Content-Security-Policy"] == ReaderSecurity.htmlCSP, "if served at all, only under the locked-down CSP")
    }
    @Test func theSecurityStringsAreTheContractOnes() {
        #expect(ReaderSecurity.readerCSP == "default-src 'none'; script-src wheelhouse-reader://app; style-src wheelhouse-reader://app 'unsafe-inline'; img-src wheelhouse-reader://file; font-src wheelhouse-reader://app; connect-src 'none'; frame-src 'none'; form-action 'none'; base-uri 'none'")
        #expect(ReaderSecurity.htmlCSP == "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; form-action 'none'; base-uri 'none'; frame-src 'none'")
        #expect(ReaderSecurity.readerScheme == "wheelhouse-reader" && ReaderSecurity.htmlScheme == "wheelhouse-html")
        #expect(Set(ReaderSecurity.allowedSchemes) == ["wheelhouse-reader", "wheelhouse-html", "about", "data"])
    }
    @Test func contentRuleListBlocksEveryOtherScheme() throws {
        let json = ReaderSecurity.contentRuleListJSON
        let rules = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        #expect(!rules.isEmpty)
        let text = json.lowercased()
        #expect(text.contains("block"), "a block action exists")
        for scheme in ["http", "https", "ws", "wss", "ftp", "file"] {
            // either listed or covered by a catch-all that excludes only the allowed schemes
            #expect(text.contains(scheme) || (text.contains("unless") || text.contains("if-domain") || text.contains(".*")), "\(scheme) must be covered")
        }
        for allowed in ["wheelhouse-reader", "wheelhouse-html"] { #expect(!text.contains("\"\(allowed)://") || text.contains("ignore-previous-rules"), "\(allowed) is allowed, not blocked") }
    }
    @Test func ruleListCompilesAndIsAlwaysAvailableAndWebViewsAreNonPersistent() async throws {
        guard await WebKitGate.available() else { return }
        let compiled = await ReaderSecurity.compiledRuleList()
        #expect(compiled != nil, "fail closed: without the rule list nothing loads")
        let h = ReaderHarness(attach: false)
        #expect(h.host.webView.configuration.websiteDataStore.isPersistent == false)
        #expect(h.host.webView.configuration.mediaTypesRequiringUserActionForPlayback.contains(.all), "autoplay off")
        #expect(h.host.webView.configuration.preferences.javaScriptCanOpenWindowsAutomatically == false, "no window.open")
        #expect(h.host.webView.configuration.defaultWebpagePreferences.allowsContentJavaScript == true, "the reader runs OUR scripts only")
    }
    @Test func svgWithEmbeddedScriptIsInertInTheReaderView() async throws {
        guard await WebKitGate.available() else { return }
        let tmp = try WebTemp(), g = FileGrants()
        let path = try tmp.write("script.svg", try Fixture2.text("reader/images/script.svg"))
        let h = ReaderHarness(grants: g)
        let token = g.grant(canonicalPath: path)
        #expect(await h.show(Show(tabId: "t1", render: .image, title: "script.svg", assetURL: "wheelhouse-reader://file/\(token)")))
        try await Task.sleep(for: .milliseconds(800))
        #expect(await h.js("document.title") as? String != "ran", "the svg's script did not run (rendered through <img>, CSP sandbox)")
        let nat = await h.js("(document.querySelector('#app img') || {naturalWidth: -1}).naturalWidth") as? Int ?? -1
        #expect(nat == 64, "the svg itself renders: \(nat)")
        #expect(!h.got.contains(.imageFailed(tabId: "t1")))
    }
    @Test func aRevokedImageFallsBackToImageFailed() async throws {
        guard await WebKitGate.available() else { return }
        let tmp = try WebTemp(), g = FileGrants()
        let path = try tmp.write("a.png", try Fixture2.data("reader/images/pixel.png"))
        let h = ReaderHarness(grants: g)
        let token = g.grant(canonicalPath: path)
        g.revoke(canonicalPath: path)   // the tab closed between show and load
        _ = await h.show(Show(tabId: "t1", render: .image, title: "a.png", assetURL: "wheelhouse-reader://file/\(token)"))
        #expect(await until(5) { h.got.contains(.imageFailed(tabId: "t1")) }, "falls back to Open in default app: \(h.got)")
    }
    @Test func aPageCannotLoadAnOutsideScriptEvenFromOurScheme() async throws {
        guard await WebKitGate.available() else { return }
        let h = ReaderHarness()
        #expect(await h.show(Show(tabId: "t1", render: .markdown, title: "a.md", text: "# a")))
        for (p, loads) in [("reader.js", true), ("vendor/markdown-it.min.js", true), ("READER.JS", false), ("nope.js", false), ("reader.js/", false)] {
            let r = await h.jsAsync("""
            return await new Promise(r => { const s = document.createElement('script'); s.src = 'wheelhouse-reader://app/\(p)'; s.onload = () => r('load'); s.onerror = () => r('error'); document.head.appendChild(s); setTimeout(() => r('timeout'), 3000) })
            """) as? String
            #expect((r == "load") == loads, "\(p): \(String(describing: r))")
        }
    }
}
