import AppKit
import SwiftUI
import WebKit

/// `WKWebView` that never forwards a key to a terminal. Esc in full mode is consumed through `escapeHandler`;
/// every other key goes to `super`. `performKeyEquivalent` is untouched (the main menu keeps first refusal).
public final class ReaderWebView: WKWebView {
    /// Return true when Esc was handled (size == full). TODO(owner C/B): wired by the shell.
    public var escapeHandler: (() -> Bool)?
    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, escapeHandler?() == true { return }
        super.keyDown(with: event)
    }
}

/// Owns the single reader web view for the app's lifetime (R6: same instance across size changes).
/// TODO(owner B): scheme handlers, content rule list, CSP, navigation policy, JS bridge, theme, queued sends.
@MainActor public final class WebReaderHost: NSObject, ReaderBridge {
    public let webView: ReaderWebView
    public var onMessage: ((WebMessage) -> Void)?
    public private(set) var isReady = false
    public private(set) var queued: [HostMessage] = []

    public override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        webView = ReaderWebView(frame: .zero, configuration: cfg)
        super.init()
    }
    public func send(_ m: HostMessage) { queued.append(m) }   // stub: nothing is delivered yet
}

/// SwiftUI wrapper: returns the host's own web view, never a new one.
public struct ReaderWebContainer: NSViewRepresentable {
    let host: WebReaderHost
    public init(host: WebReaderHost) { self.host = host }
    public func makeNSView(context: Context) -> ReaderWebView { host.webView }
    public func updateNSView(_ nsView: ReaderWebView, context: Context) {}
}
