import Testing
import Foundation
@testable import WheelhouseReader

// docs/contracts/m6.md 6.4. Pure, tolerant, case-insensitive. External = anything that is not a data: URL or a same-document fragment.
@Suite struct HTMLScanTests {
    static func scan(_ body: String) -> HTMLReport { HTMLScan.analyze("<!doctype html><html><head></head><body>\(body)</body></html>") }
    static func kinds(_ r: HTMLReport) -> [ExternalRef.Kind] { r.externalRefs.map(\.kind) }

    @Test func bannerClockLikePageIsClean() throws {
        let r = HTMLScan.analyze(try Fixture.text("reader/banner-clock-like.html"))
        #expect(r.needsScript == false && r.externalRefs.isEmpty && r.inlineScriptCount == 0, "\(r)")
        #expect(r.isClean, "no notice for the banner-clock-like fixture")
    }
    @Test func emptyAndPlain() {
        #expect(HTMLScan.analyze("").isClean)
        #expect(Self.scan("<p>hello</p>").isClean)
    }
    @Test func inlineScript() {
        let r = Self.scan("<script>document.title='x'</script>")
        #expect(r.needsScript && r.inlineScriptCount == 1 && r.externalRefs.isEmpty && !r.isClean)
        #expect(Self.scan("<script>a()</script><p>x</p><script>b()</script>").inlineScriptCount == 2)
    }
    @Test func externalScript() {
        let r = Self.scan(#"<script src="https://cdn.example.com/x.js"></script>"#)
        #expect(r.needsScript && Self.kinds(r) == [.script] && r.externalRefs.first?.target.contains("cdn.example.com/x.js") == true)
        #expect(Self.kinds(Self.scan(#"<script src="app.js"></script>"#)) == [.script], "a relative file is external too (relative assets are blocked)")
        #expect(Self.kinds(Self.scan(#"<script src='//cdn.example.com/x.js'></script>"#)) == [.script], "protocol-relative")
    }
    @Test func stylesheetLink() {
        #expect(Self.kinds(Self.scan(#"<link rel=stylesheet href=https://cdn.example.com/a.css>"#)) == [.stylesheet])
        #expect(Self.kinds(Self.scan(#"<link rel="stylesheet" href="a.css">"#)) == [.stylesheet])
        #expect(Self.kinds(Self.scan(#"<link href="a.css" rel="stylesheet">"#)) == [.stylesheet], "attribute order")
    }
    @Test func cssImportAndUrl() {
        let imp = HTMLScan.analyze(#"<style>@import url("https://x.example/a.css"); body{color:red}</style>"#)
        #expect(imp.externalRefs.contains { $0.kind == .import }, "\(imp)")
        let imp2 = HTMLScan.analyze(#"<style>@import 'a.css';</style>"#)
        #expect(imp2.externalRefs.contains { $0.kind == .import })
        let url = HTMLScan.analyze("<style>body{background:url(http://x.example/bg.png)}</style>")
        #expect(!url.externalRefs.isEmpty && !url.isClean, "url(http...) is external")
        let quoted = HTMLScan.analyze(#"<style>body{background:url("bg.png")}</style>"#)
        #expect(!quoted.externalRefs.isEmpty)
        let inlineStyle = Self.scan(#"<div style="background:url(http://x.example/a.png)"></div>"#)
        #expect(!inlineStyle.externalRefs.isEmpty, "url() in a style attribute")
        let font = HTMLScan.analyze("<style>@font-face{font-family:F;src:url(f.woff2)}</style>")
        #expect(!font.externalRefs.isEmpty)
    }
    @Test func dataAndFragmentUrlsAreNotExternal() {
        #expect(HTMLScan.analyze("<style>body{background:url(data:image/png;base64,AAAA)}</style>").isClean)
        #expect(HTMLScan.analyze(#"<style>body{background:url("data:image/svg+xml;utf8,<svg/>")}</style>"#).isClean)
        #expect(HTMLScan.analyze("<style>.a{fill:url(#grad)}</style>").isClean, "same-document fragment")
        #expect(Self.scan(##"<svg><use href="#icon"/></svg><a href="#top">top</a>"##).isClean)
    }
    @Test func imageHttpVsData() {
        #expect(Self.kinds(Self.scan(#"<img src="http://x.example/a.png">"#)) == [.image])
        #expect(Self.kinds(Self.scan(#"<img src="a.png">"#)) == [.image])
        #expect(Self.scan(#"<img src="data:image/png;base64,iVBORw0KGgo=" alt="x">"#).isClean, "data: images work in the preview")
        #expect(Self.scan(#"<svg width="10" height="10"><rect width="10" height="10"/></svg>"#).isClean, "inline svg")
    }
    @Test func srcset() {
        #expect(Self.kinds(Self.scan(#"<img srcset="a.png 1x, b.png 2x" src="data:image/gif;base64,R0lGOD">"#)).contains(.image))
        #expect(Self.kinds(Self.scan(#"<picture><source srcset="https://x.example/a.webp"><img src="data:image/gif;base64,R0lGOD"></picture>"#)).isEmpty == false)
        #expect(Self.scan(#"<img srcset="data:image/png;base64,AAAA 1x">"#).isClean)
    }
    @Test func frameMediaFormMetaRefresh() {
        #expect(Self.kinds(Self.scan(#"<iframe src="https://x.example/"></iframe>"#)) == [.frame])
        #expect(Self.kinds(Self.scan(#"<iframe src="inner.html"></iframe>"#)) == [.frame])
        #expect(Self.kinds(Self.scan(#"<video src="a.mp4"></video>"#)) == [.media])
        #expect(Self.kinds(Self.scan(#"<audio src="https://x.example/a.mp3"></audio>"#)) == [.media])
        #expect(Self.kinds(Self.scan(#"<video><source src="a.webm"></video>"#)).contains(.media))
        #expect(Self.kinds(Self.scan(#"<form action="https://x.example/post"><input></form>"#)) == [.form])
        #expect(Self.kinds(HTMLScan.analyze(#"<meta http-equiv="refresh" content="0;url=https://x.example/">"#)) == [.metaRefresh])
        #expect(Self.kinds(HTMLScan.analyze(#"<META HTTP-EQUIV=Refresh CONTENT="5">"#)) == [.metaRefresh], "refresh without a url too")
        #expect(HTMLScan.analyze(#"<meta charset="utf-8"><meta name="viewport" content="width=device-width">"#).isClean)
    }
    @Test func uppercaseTagsAndAttributes() {
        let r = Self.scan(#"<SCRIPT SRC="https://x.example/a.js"></SCRIPT><IMG SRC="HTTP://x.example/a.png"><LINK REL="STYLESHEET" HREF="a.css">"#)
        #expect(r.needsScript && Set(Self.kinds(r)) == [.script, .image, .stylesheet])
        #expect(Self.scan("<SCRIPT>x()</SCRIPT>").inlineScriptCount == 1)
    }
    @Test func attributesSplitAcrossLines() {
        let r = Self.scan("<img\n   alt=\"x\"\n   src=\n\t'http://x.example/a.png'\n>")
        #expect(Self.kinds(r) == [.image], "\(r)")
        let s = Self.scan("<script\n  src=\"a.js\"\n></script>")
        #expect(s.needsScript && Self.kinds(s) == [.script])
    }
    @Test func commentedOutMarkupIsIgnored() {
        #expect(Self.scan("<!-- <script>alert(1)</script> -->").isClean)
        #expect(Self.scan(#"<!-- <img src="http://x.example/a.png"> --><p>ok</p>"#).isClean)
        let mixed = Self.scan("<!-- <script>no</script> --><script>yes()</script>")
        #expect(mixed.inlineScriptCount == 1)
    }
    @Test func theWordScriptInTextIsNotAScript() {
        #expect(Self.scan("<p>Write a script, then run the script.</p><b>script</b> scripts &lt;script&gt;").isClean)
        #expect(Self.scan("<p>javascript is a language; typescript too</p>").isClean)
        #expect(Self.scan(#"<p class="script" id="script">x</p>"#).isClean)
    }
    @Test func anchorsAreNotLoads() {
        #expect(Self.scan(#"<a href="https://example.com/docs">docs</a> <a href="other.html">next</a>"#).isClean,
                "a link is followed only by a user click (routed through LinkResolver); it loads nothing")
    }
    @Test func inlineEventHandlersNeedScript() {
        // AMBIGUOUS (notes): stricter reading, onclick/onload attributes mean the page needs scripts, so the notice shows
        #expect(Self.scan(#"<button onclick="go()">x</button>"#).needsScript)
        #expect(Self.scan(#"<body onload="init()"></body>"#).needsScript)
    }
    @Test func malformedInputDoesNotCrash() {
        for s in ["<", "<script", "<img src=", "<!--", "<style>url(", "<<<>>>", String(repeating: "<script>", count: 2000), "\u{0}<img src=\u{0}>"] {
            _ = HTMLScan.analyze(s)
        }
        let big = String(repeating: "<p>text</p>\n", count: 50_000)
        #expect(HTMLScan.analyze(big).isClean)
    }
}
