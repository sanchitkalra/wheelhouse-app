import Testing
import AppKit
import WebKit
import Foundation
import WheelhouseCore
@testable import WheelhouseReader

// docs/contracts/m6.md 6.1.4: every navigation but the initial load and same-document fragments is cancelled; link activations become openLink
// and go through LinkResolver (web -> browser, file -> tab, rest ignored). The glue below is exactly the shell's (2.2): resolve, then open or hand to URLOpening.
@MainActor @Suite(.serialized) struct NavigationPolicyTests {
    /// Reader links as the shell wires them: href + document directory -> LinkResolver -> ReaderModel / URLOpening.
    @MainActor final class Glue {
        let rig = ModelRig2()
        var doc: String
        init(doc: String) { self.doc = doc }
        func handle(_ href: String) {
            let t = LinkResolver.resolve(href, cwd: (doc as NSString).deletingLastPathComponent, home: "/Users/none", files: rig.probe)
            switch t {
            case .web(let u): rig.urls.openInBrowser(u)
            case .file: rig.model.open(t, origin: .readerLink, worktree: nil)
            case .ignored: break
            }
        }
    }
    static let md = """
    # Top

    [web](https://example.com/x) [rel](other.md) [missing](missing.png) [js](javascript:alert(1)) [data](data:text/html,x) [frag](#bottom)

    \(String(repeating: "filler\n\n", count: 120))
    ## Bottom
    end
    """

    func setup() async -> (ReaderHarness, Glue)? {
        guard await WebKitGate.available() else { return nil }
        let g = Glue(doc: "/work/docs/main.md")
        g.rig.probe.files["/work/docs/other.md"] = .regular; g.rig.loader.texts["/work/docs/other.md"] = "# other"
        let h = ReaderHarness(size: CGSize(width: 800, height: 600))
        h.host.onMessage = { [unowned h] m in h.got.append(m); if case .openLink(_, let href) = m { g.handle(href) } }
        guard await h.show(Show(tabId: "t1", render: .markdown, title: "main.md", text: Self.md)) else { return nil }
        return (h, g)
    }
    func click(_ h: ReaderHarness, _ text: String) async {
        _ = await h.js("(Array.from(document.querySelectorAll('a')).find(a => a.textContent === '\(text)') || {click(){}}).click()")
        try? await Task.sleep(for: .milliseconds(400))
    }

    @Test func webLinkCancelsNavigationAndGoesToTheBrowser() async throws {
        guard let (h, g) = await setup() else { return }
        let url = h.host.webView.url
        await click(h, "web")
        #expect(h.host.webView.url == url, "the navigation is cancelled")
        #expect(g.rig.urls.calls == [.browser(URL(string: "https://example.com/x")!)])
        #expect(g.rig.model.tabs.isEmpty)
    }
    @Test func relativeMarkdownLinkOpensATabWithAGrant() async throws {
        guard let (h, g) = await setup() else { return }
        await click(h, "rel")
        #expect(g.rig.model.tabs.map(\.path) == ["/work/docs/other.md"] && g.rig.grants.isGranted("/work/docs/other.md"))
        #expect(g.rig.urls.calls.isEmpty)
        #expect(h.host.webView.url?.absoluteString == "wheelhouse-reader://app/reader.html", "the reader page itself never navigated")
    }
    @Test func missingTargetIsIgnored() async throws {
        guard let (h, g) = await setup() else { return }
        await click(h, "missing")
        #expect(g.rig.model.tabs.isEmpty && g.rig.urls.calls.isEmpty)
    }
    @Test func javascriptAndDataLinksAreDead() async throws {
        guard let (h, g) = await setup() else { return }
        let hrefs = await h.js("Array.from(document.querySelectorAll('#app a')).map(a => a.getAttribute('href') || '').join('|')") as? String ?? ""
        #expect(!hrefs.lowercased().contains("javascript:") && !hrefs.lowercased().contains("data:"), "markdown-it validateLink + our allow-list: \(hrefs)")
        let before = h.host.webView.url
        await click(h, "js"); await click(h, "data")
        #expect(h.host.webView.url == before && g.rig.model.tabs.isEmpty && g.rig.urls.calls.isEmpty)
        #expect(await h.js("document.title") as? String != "x")
    }
    @Test func fragmentLinksScrollInPlace() async throws {
        guard let (h, g) = await setup() else { return }
        let y0 = await h.js("window.scrollY") as? Double ?? -1
        let url = h.host.webView.url
        await click(h, "frag")
        let y1 = await h.js("window.scrollY") as? Double ?? -1
        #expect(y1 > y0 + 100, "scrolled to the heading: \(y0) -> \(y1)")
        #expect(h.host.webView.url == url || h.host.webView.url?.absoluteString.hasPrefix("wheelhouse-reader://app/reader.html") == true)
        #expect(g.rig.model.tabs.isEmpty && g.rig.urls.calls.isEmpty, "no tab, no browser")
    }
    @Test func windowOpenReturnsNil() async throws {
        guard let (h, _) = await setup() else { return }
        let isNull = await h.js("window.open('wheelhouse-reader://app/reader.html') === null") as? Bool
        #expect(isNull == true, "createWebViewWith returns nil: no new windows")
    }
    @Test func locationAssignmentsAreCancelled() async throws {
        guard let (h, _) = await setup() else { return }
        let url = h.host.webView.url
        _ = await h.js("location.href = 'https://example.com/away'")
        _ = await h.js("location.assign('data:text/html,<b>x</b>')")
        _ = await h.js("location.replace('wheelhouse-reader://app/diff.js')")
        try await Task.sleep(for: .milliseconds(600))
        #expect(h.host.webView.url == url, "every non-fragment navigation is cancelled: \(String(describing: h.host.webView.url))")
    }
    @Test func previewLinkActivationBecomesOpenLinkAndNeverNavigates() async throws {
        guard await WebKitGate.available() else { return }
        let tmp = try WebTemp(), g = FileGrants()
        let path = try tmp.write("p.html", "<html><body><a id=w href='https://example.com/z'>w</a><a id=r href='other.md'>r</a><a id=j href='javascript:alert(1)'>j</a><a id=f href='#bottom'>f</a><div style='height:3000px'></div><p id=bottom>b</p></body></html>")
        var links: [String] = []
        let ctl = HTMLPreviewController(grants: g) { links.append($0) }
        ctl.show(token: g.grant(canonicalPath: path))
        _ = await until(10) { ctl.webView.url != nil && !ctl.webView.isLoading }
        let url = ctl.webView.url
        for id in ["w", "r", "j"] { _ = try await ctl.webView.evaluateJavaScript("document.getElementById('\(id)').click()"); try await Task.sleep(for: .milliseconds(250)) }
        #expect(ctl.webView.url == url, "no navigation")
        #expect(links.contains("https://example.com/z") && links.contains("other.md"), "link activations reach the shell: \(links)")
        let before = links.count
        _ = try await ctl.webView.evaluateJavaScript("document.getElementById('f').click()")
        try await Task.sleep(for: .milliseconds(300))
        #expect(links.count == before, "a fragment link scrolls in place and is not an openLink")
        #expect(ctl.webView.url == url || ctl.webView.url?.absoluteString.hasPrefix(url?.absoluteString ?? "?") == true)
    }
}

/// ReaderModel with fakes (the web tests live in another target, so the rig is repeated here).
@MainActor final class ModelRig2 {
    let grants = FileGrants(), probe = FakeFileProbe(), loader = FakeLoader(), watcher = FakeFileWatcher(), diffs = FakeDiffProvider(), urls = FakeURLOpener()
    let model: ReaderModel
    init() { model = ReaderModel(grants: grants, probe: probe, loader: loader, watcher: watcher, diffs: diffs, urls: urls) }
}
