import SwiftUI
import AppKit

/// Tells the model when the window's first responder is inside the reader web view (key context `.reader`, m6 7.5).
/// KVO on `NSWindow.firstResponder`: no polling, nothing to forward.
struct ReaderFocusProbe: NSViewRepresentable {
    let webView: NSView?
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> ProbeView { ProbeView() }
    func updateNSView(_ v: ProbeView, context: Context) { v.webView = webView; v.onChange = onChange; v.attach() }

    final class ProbeView: NSView {
        var webView: NSView?
        var onChange: (Bool) -> Void = { _ in }
        private var token: NSKeyValueObservation?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); attach() }
        func attach() {
            token = window?.observe(\.firstResponder, options: [.initial, .new]) { [weak self] w, _ in
                let inside = (w.firstResponder as? NSView).map { v in self?.webView.map { v === $0 || v.isDescendant(of: $0) } ?? false } ?? false
                DispatchQueue.main.async { self?.onChange(inside) }
            }
        }
        deinit { token?.invalidate() }
    }
}
