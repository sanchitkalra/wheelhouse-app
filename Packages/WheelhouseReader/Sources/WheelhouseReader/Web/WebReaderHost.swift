import AppKit
import SwiftUI
import WebKit

/// `WKWebView` that never forwards a key to a terminal. Esc in full mode is consumed through `escapeHandler`;
/// every other key goes to `super`. `performKeyEquivalent` is untouched (the main menu keeps first refusal).
public final class ReaderWebView: WKWebView {
    /// Return true when Esc was handled (size == full). Wired by the shell.
    public var escapeHandler: (() -> Bool)?
    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, escapeHandler?() == true { return }
        super.keyDown(with: event)
    }
}

/// Owns the single reader web view for the app's lifetime (R6: same instance across size changes).
/// Layers (contract 6.1): CSP header via `SchemeHandler`, content rule list, navigation policy, no file:// loads.
@MainActor public final class WebReaderHost: NSObject, ReaderBridge {
    public let webView: ReaderWebView
    public var onMessage: ((WebMessage) -> Void)?
    public private(set) var isReady = false
    public private(set) var queued: [HostMessage] = []
    /// Tab last shown; JS messages for any other tab are dropped.
    public private(set) var activeTabID: String?
    private var lastTheme: ThemePayload?, lastShow: Show?

    /// `loadsPage: false` builds the web view without loading (tests of the configuration).
    public init(grants: FileGrants = FileGrants(), loadsPage: Bool = true) {
        let cfg = ReaderSecurity.lockedConfiguration()
        let handler = SchemeHandler { ReaderSchemes.readerReply(for: $0, grants: grants) }
        cfg.setURLSchemeHandler(handler, forURLScheme: ReaderSecurity.readerScheme)
        let script = ScriptHandler()
        cfg.userContentController.add(script, contentWorld: .page, name: "wheelhouse")
        webView = ReaderWebView(frame: .zero, configuration: cfg)
        super.init()
        script.host = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        #if DEBUG
        webView.isInspectable = true
        #endif
        if loadsPage { loadPage() }
    }

    private func loadPage() {
        Task { [weak self] in
            // Fail closed: without the rule list nothing is loaded.
            guard let rules = await ReaderSecurity.compiledRuleList(), let self else { return }
            self.webView.configuration.userContentController.add(rules)
            self.webView.load(URLRequest(url: ReaderSecurity.readerURL))
        }
    }

    public func send(_ m: HostMessage) {
        switch m {
        case .theme(let t): lastTheme = t; webView.appearance = ReaderTheme.appearance(for: t.scheme)
        case .show(let s): activeTabID = s.tabId; lastShow = s
        case .clear: activeTabID = nil; lastShow = nil
        default: break
        }
        if isReady { deliver(m) } else { queued.append(m) }
    }

    private func deliver(_ m: HostMessage) {
        guard let data = BridgeCodec.encode(m), let obj = try? JSONSerialization.jsonObject(with: data) else { return }
        nonisolated(unsafe) let arg = obj
        webView.callAsyncJavaScript("window.wheelhouse.receive(m)", arguments: ["m": arg], in: nil, in: .page) { _ in }
    }

    fileprivate func receive(_ body: Any) {
        guard let s = body as? String, let m = BridgeCodec.decodeWeb(s), BridgeCodec.accept(m, activeTab: activeTabID) else { return }
        if case .ready = m {
            isReady = true
            let q = queued; queued = []
            q.forEach(deliver)
        }
        onMessage?(m)
    }
}

/// Weak proxy: `WKUserContentController` retains its handlers.
@MainActor private final class ScriptHandler: NSObject, WKScriptMessageHandler {
    weak var host: WebReaderHost?
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) { host?.receive(message.body) }
}

extension WebReaderHost: WKNavigationDelegate, WKUIDelegate {
    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        // Reader links never navigate: JS turns clicks into `openLink`; a link activation reaching here is simply cancelled.
        let d = ReaderSecurity.decide(url: action.request.url, type: .init(action.navigationType),
                                      isMainFrame: action.targetFrame?.isMainFrame ?? false, document: ReaderSecurity.readerURL)
        return d == .allow ? .allow : .cancel
    }
    public func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        response.isForMainFrame && response.canShowMIMEType ? .allow : .cancel   // no downloads
    }
    public func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                        windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isReady = false
        queued = [lastTheme.map(HostMessage.theme), lastShow.map(HostMessage.show)].compactMap { $0 }
        webView.load(URLRequest(url: ReaderSecurity.readerURL))
    }
}

/// SwiftUI wrapper: returns the host's own web view, never a new one.
public struct ReaderWebContainer: NSViewRepresentable {
    let host: WebReaderHost
    public init(host: WebReaderHost) { self.host = host }
    public func makeNSView(context: Context) -> ReaderWebView { host.webView }
    public func updateNSView(_ nsView: ReaderWebView, context: Context) {}
}
