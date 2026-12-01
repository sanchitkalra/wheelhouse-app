import Testing
import AppKit
import WebKit
import Network
import Foundation
import WheelhouseCore
import WheelhouseUI
@testable import WheelhouseReader

// Shared support for the WebKit integration tests (docs/contracts/m6.md section 8, `WheelhouseReaderWebTests`).
// Real WKWebViews, but no real network: a loopback listener on 127.0.0.1 only COUNTS connection attempts.
// When WebKit cannot initialise (headless CI without a window server) the tests report why and return: see `WebKitGate`.

/// Counts TCP connections to 127.0.0.1:<port>. Every probe URL in the fixtures points here; the expected count is 0.
final class LoopbackCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    private var _paths: [String] = []
    let listener: NWListener
    var count: Int { lock.lock(); defer { lock.unlock() }; return n }
    var port: UInt16 { listener.port?.rawValue ?? 0 }
    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] c in
            self?.lock.lock(); self?.n += 1; self?.lock.unlock()
            c.cancel()
        }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.start(queue: .global())
        _ = ready.wait(timeout: .now() + 3)
    }
    deinit { listener.cancel() }
}

enum WebKitGate {
    @MainActor static var checked: Bool?
    /// True when a WKWebView can load and run a script in this process. Cached.
    @MainActor static func available() async -> Bool {
        if let c = checked { return c }
        _ = NSApplication.shared
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        wv.loadHTMLString("<html><body>ok</body></html>", baseURL: nil)
        let end = Date().addingTimeInterval(8)
        var ok = false
        while Date() < end {
            if !wv.isLoading, let v = try? await wv.evaluateJavaScript("document.body ? document.body.textContent : ''") as? String, v == "ok" { ok = true; break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        checked = ok
        if !ok { print("SKIP: WebKit cannot initialise headless in this environment; WheelhouseReaderWebTests proved nothing here") }
        return ok
    }
}

@MainActor func until(_ seconds: Double = 10, _ cond: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if cond() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
    return cond()
}

/// A temp directory with files; removed on deinit. Paths are canonical (the grant key).
final class WebTemp {
    let dir: URL
    init() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("wheelhouse-web-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        dir = u.resolvingSymlinksInPath()
    }
    deinit { try? FileManager.default.removeItem(at: dir) }
    @discardableResult func write(_ name: String, _ text: String) throws -> String {
        let u = dir.appendingPathComponent(name); try text.write(to: u, atomically: true, encoding: .utf8); return u.path
    }
    @discardableResult func write(_ name: String, _ data: Data) throws -> String {
        let u = dir.appendingPathComponent(name); try data.write(to: u); return u.path
    }
}

enum Fixture2 {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Tests/Fixtures")
    static func text(_ rel: String) throws -> String { try String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8) }
    static func data(_ rel: String) throws -> Data { try Data(contentsOf: root.appendingPathComponent(rel)) }
    /// Fixture with __PORT__ (the loopback counter) and __SENTINEL__ (a file:// target) filled in.
    static func probe(_ rel: String, port: UInt16, sentinel: String = "/etc/hosts") throws -> String {
        try text(rel).replacingOccurrences(of: "__PORT__", with: String(port)).replacingOccurrences(of: "file:///etc/hosts", with: "file://" + sentinel)
    }
}

/// A reader host collecting every message from JS.
@MainActor final class ReaderHarness {
    let host: WebReaderHost
    let grants: FileGrants
    var got: [WebMessage] = []
    var window: NSWindow?
    init(grants: FileGrants = FileGrants(), theme: Theme = .dark, size: CGSize = CGSize(width: 900, height: 700), attach: Bool = true) {
        self.grants = grants
        host = WebReaderHost(grants: grants)
        host.onMessage = { [unowned self] in got.append($0) }
        host.send(.theme(ReaderTheme.make(theme)))
        host.webView.frame = NSRect(origin: .zero, size: size)
        if attach {
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            w.contentView = host.webView; w.orderFrontRegardless(); window = w
        }
    }
    deinit { MainActor.assumeIsolated { window?.orderOut(nil) } }
    func rendered(_ tab: String) -> (ms: Double, lines: Int)? {
        for m in got { if case .rendered(let t, let ms, let l) = m, t == tab { return (ms, l) } }
        return nil
    }
    var renderedCount: Int { got.filter { if case .rendered = $0 { true } else { false } }.count }
    /// Sends `show` and waits for its `rendered` message.
    @discardableResult func show(_ s: Show, wait: Double = 15) async -> Bool {
        host.send(.show(s))
        return await until(wait) { self.rendered(s.tabId) != nil }
    }
    func js(_ script: String) async -> Any? { try? await host.webView.evaluateJavaScript(script) }
    /// For scripts that return a Promise (`await` inside): callAsyncJavaScript in the page world.
    func jsAsync(_ body: String) async -> Any? { try? await host.webView.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .page) }
    func outline(_ tab: String) -> [OutlineItem]? { for m in got { if case .outline(let t, let i) = m, t == tab { return i } }; return nil }
    func openLinks(_ tab: String) -> [String] { got.compactMap { if case .openLink(let t, let h) = $0, t == tab { h } else { nil } } }
}

/// `rgb(r, g, b)` for a `#rrggbb` token as getComputedStyle prints it.
func cssRGB(_ hex: String) -> String? {
    var h = hex.trimmingCharacters(in: .whitespaces); if h.hasPrefix("#") { h.removeFirst() }
    guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
    return "rgb(\((v >> 16) & 255), \((v >> 8) & 255), \(v & 255))"
}

enum WebSnapshot {
    /// PNG of the web view's current pixels (the helper the contract asks for: WKWebView.takeSnapshot).
    @MainActor static func png(_ wv: WKWebView) async throws -> Data {
        let cfg = WKSnapshotConfiguration(); cfg.rect = wv.bounds
        let image: NSImage = try await withCheckedThrowingContinuation { c in
            wv.takeSnapshot(with: cfg) { img, err in if let img { c.resume(returning: img) } else { c.resume(throwing: err ?? CocoaError(.fileReadUnknown)) } }
        }
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return png
    }
    @MainActor static func save(_ wv: WKWebView, _ name: String) async throws -> Int {
        let png = try await png(wv)
        let dir = WheelhouseSnapshot.outputDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent(name))
        return png.count
    }
}
