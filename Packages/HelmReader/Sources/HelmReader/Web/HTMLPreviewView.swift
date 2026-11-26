import AppKit
import SwiftUI
import WebKit

/// Separate web view for HTML preview: JavaScript disabled, no message handler, no bridge (contract 6.1.2).
/// TODO(owner B): `helm-html://doc/<token>` scheme handler, CSP header, content rule list, navigation policy, appearance.
public struct HTMLPreviewView: NSViewRepresentable {
    public var token: AssetToken?
    public var theme: ThemePayload?
    public init(token: AssetToken?, theme: ThemePayload? = nil) { self.token = token; self.theme = theme }

    public func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = false
        return WKWebView(frame: .zero, configuration: cfg)
    }
    public func updateNSView(_ nsView: WKWebView, context: Context) {}
}
