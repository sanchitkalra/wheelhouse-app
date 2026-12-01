import AppKit
import SwiftUI
import WebKit

/// Separate web view for HTML preview (contract 6.1.2): JavaScript disabled, NO message handler, no bridge. Bytes come from
/// `wheelhouse-html://doc/<token>` with the CSP as a response header. Link activations go to `onOpenLink` (shell -> LinkResolver).
@MainActor public final class HTMLPreviewController: NSObject, WKNavigationDelegate, WKUIDelegate {
    public let webView: WKWebView
    public var onOpenLink: ((String) -> Void)?
    private var document: URL?
    private var loaded: (token: AssetToken, generation: Int)?
    private var rulesReady = false

    public init(grants: FileGrants, onOpenLink: ((String) -> Void)? = nil) {
        let cfg = ReaderSecurity.lockedConfiguration()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = false
        cfg.setURLSchemeHandler(SchemeHandler { ReaderSchemes.htmlReply(for: $0, grants: grants) }, forURLScheme: ReaderSecurity.htmlScheme)
        webView = WKWebView(frame: .zero, configuration: cfg)   // no userContentController handlers registered
        self.onOpenLink = onOpenLink
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        #if DEBUG
        webView.isInspectable = true
        #endif
        Task { [weak self] in
            guard let rules = await ReaderSecurity.compiledRuleList(), let self else { return }   // fail closed
            self.webView.configuration.userContentController.add(rules)
            self.rulesReady = true
            self.reloadPending()
        }
    }

    /// Load `token`'s document; the same token + generation is a no-op, a bumped generation reloads (file changed).
    public func show(token: AssetToken?, generation: Int = 0) {
        guard let token else { loaded = nil; document = nil; webView.loadHTMLString("", baseURL: nil); return }
        guard loaded?.token != token || loaded?.generation != generation else { return }
        loaded = (token, generation)
        reloadPending()
    }
    public func apply(_ theme: ThemePayload) { webView.appearance = ReaderTheme.appearance(for: theme.scheme) }   // live; no reload

    private func reloadPending() {
        guard rulesReady, let l = loaded, let url = URL(string: "\(ReaderSecurity.htmlScheme)://doc/\(l.token)") else { return }
        document = url
        webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        switch ReaderSecurity.decide(url: action.request.url, type: .init(action.navigationType),
                                     isMainFrame: action.targetFrame?.isMainFrame ?? false, document: document) {
        case .allow: return .allow
        case .cancel: return .cancel
        case .openLink(let href): onOpenLink?(href); return .cancel
        }
    }
    public func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        response.isForMainFrame && response.canShowMIMEType ? .allow : .cancel
    }
    public func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                        windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
}

public struct HTMLPreviewView: NSViewRepresentable {
    public var token: AssetToken?
    public var theme: ThemePayload?
    public var grants: FileGrants
    public var generation: Int
    public var onOpenLink: ((String) -> Void)?
    public init(token: AssetToken?, theme: ThemePayload? = nil, grants: FileGrants, generation: Int = 0, onOpenLink: ((String) -> Void)? = nil) {
        self.token = token; self.theme = theme; self.grants = grants; self.generation = generation; self.onOpenLink = onOpenLink
    }
    public func makeCoordinator() -> HTMLPreviewController { HTMLPreviewController(grants: grants, onOpenLink: onOpenLink) }
    public func makeNSView(context: Context) -> WKWebView { context.coordinator.webView }
    public func updateNSView(_ nsView: WKWebView, context: Context) {
        let c = context.coordinator
        c.onOpenLink = onOpenLink
        if let theme { c.apply(theme) }
        c.show(token: token, generation: generation)
    }
}
