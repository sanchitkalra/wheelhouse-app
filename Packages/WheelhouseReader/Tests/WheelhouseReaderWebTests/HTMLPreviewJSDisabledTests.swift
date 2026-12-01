import Testing
import AppKit
import WebKit
import Foundation
@testable import WheelhouseReader

// docs/contracts/m6.md R5 / 6.1.2: JavaScript is disabled in the HTML preview, there is no bridge, and the app can still evaluate scripts.
@MainActor @Suite(.serialized) struct HTMLPreviewJSDisabledTests {
    func load(_ html: String) async throws -> (HTMLPreviewController, FileGrants, WebTemp) {
        let tmp = try WebTemp(), g = FileGrants()
        let path = try tmp.write("p.html", html)
        let ctl = HTMLPreviewController(grants: g)
        ctl.show(token: g.grant(canonicalPath: path))
        _ = await until(10) { ctl.webView.url != nil && !ctl.webView.isLoading }
        try await Task.sleep(for: .milliseconds(500))
        return (ctl, g, tmp)
    }
    @Test func pageScriptsAndHandlersNeverRun() async throws {
        guard await WebKitGate.available() else { return }
        let (ctl, _, _) = try await load(try Fixture2.text("reader/probe-js.html"))
        #expect(try await ctl.webView.evaluateJavaScript("document.title") as? String == "original", "title unchanged: no inline script ran")
        #expect(try await ctl.webView.evaluateJavaScript("getComputedStyle(document.getElementById('ran')).backgroundColor") as? String == "rgb(0, 128, 0)",
                "CSS-observable marker: the script that turns it red did not run, nor did onload")
        _ = try await ctl.webView.evaluateJavaScript("document.getElementById('ran').click()")
        #expect(try await ctl.webView.evaluateJavaScript("document.title") as? String == "original", "onclick attribute did not run")
    }
    @Test func appSideEvaluateJavaScriptStillWorks() async throws {
        guard await WebKitGate.available() else { return }
        let (ctl, _, _) = try await load("<html><body><p id=a>hi</p></body></html>")
        #expect(try await ctl.webView.evaluateJavaScript("document.getElementById('a').textContent") as? String == "hi")
        #expect(try await ctl.webView.evaluateJavaScript("1 + 1") as? Int == 2)
    }
    @Test func noBridgeIsReachableFromThePage() async throws {
        guard await WebKitGate.available() else { return }
        let (ctl, _, _) = try await load("<html><body></body></html>")
        let has = try await ctl.webView.evaluateJavaScript("typeof (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.wheelhouse)") as? String
        #expect(has == "undefined", "no message handler is registered on the preview: \(String(describing: has))")
    }
    @Test func javaScriptPreferenceIsOffOnTheConfiguration() throws {
        let ctl = HTMLPreviewController(grants: FileGrants())
        #expect(ctl.webView.configuration.defaultWebpagePreferences.allowsContentJavaScript == false)
        #expect(ctl.webView.configuration.websiteDataStore.isPersistent == false, ".nonPersistent()")
    }
    @Test func inlineSVGAndDataImagesStillWork() async throws {
        guard await WebKitGate.available() else { return }
        let (ctl, _, _) = try await load("<html><body><svg id=s width=10 height=10><rect width=10 height=10 fill=green /></svg><img id=i src=\"data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7\"></body></html>")
        #expect(try await ctl.webView.evaluateJavaScript("document.getElementById('s').getBoundingClientRect().width") as? Double == 10)
        #expect(try await ctl.webView.evaluateJavaScript("document.getElementById('i').naturalWidth") as? Int == 1, "data: images load under img-src data:")
    }
    @Test func relativeAssetsAreBlocked() async throws {
        guard await WebKitGate.available() else { return }
        let tmp = try WebTemp(), g = FileGrants()
        try tmp.write("sibling.png", try Fixture2.data("reader/images/pixel.png"))
        let path = try tmp.write("p.html", "<html><body><img id=i src=\"sibling.png\"></body></html>")
        let ctl = HTMLPreviewController(grants: g)
        ctl.show(token: g.grant(canonicalPath: path))
        _ = await until(10) { ctl.webView.url != nil && !ctl.webView.isLoading }
        try await Task.sleep(for: .milliseconds(800))
        #expect(try await ctl.webView.evaluateJavaScript("document.getElementById('i').naturalWidth") as? Int == 0, "open question 3: siblings are not served in v1")
    }
}
