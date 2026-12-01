import Foundation
import WebKit

struct SchemeReply: Equatable {
    var status: Int
    var headers: [String: String]
    var body: Data
}

/// Layer 2: custom schemes with no network handler. Pure reply builders (unit-tested) + a thin `WKURLSchemeHandler`.
/// Reads are synchronous on the main thread: bounded by 25 MiB (images) / 5 MiB (html). ponytail: move off-main if it shows in the soak.
enum ReaderSchemes {
    static let maxImageBytes = 25 << 20, maxHTMLBytes = 5 << 20

    private static let app: [String: String] = [   // whitelist: bundled path -> content type
        "/reader.html": "text/html", "/reader.js": "text/javascript", "/reader.css": "text/css",
        "/diff.js": "text/javascript", "/diff.css": "text/css",
        "/vendor/markdown-it.min.js": "text/javascript", "/vendor/highlight.min.js": "text/javascript",
    ]
    private static let images: [String: String] = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp", "svg": "image/svg+xml",
        "bmp": "image/bmp", "ico": "image/x-icon", "tif": "image/tiff", "tiff": "image/tiff", "avif": "image/avif", "heic": "image/heic",
    ]

    static func notFound() -> SchemeReply {
        SchemeReply(status: 404, headers: ["Content-Type": "text/plain", "X-Content-Type-Options": "nosniff"], body: Data())
    }

    /// `wheelhouse-reader://app/<whitelisted>` (bundled) and `wheelhouse-reader://file/<token>` (granted image bytes).
    static func readerReply(for url: URL, grants: FileGrants, bundled: (String) -> Data? = ReaderSchemes.bundled) -> SchemeReply {
        guard url.scheme == ReaderSecurity.readerScheme else { return notFound() }
        switch url.host {
        case "app":
            guard url.absoluteString == "\(ReaderSecurity.readerScheme)://app\(url.path)", let mime = app[url.path], let body = bundled(String(url.path.dropFirst())) else { return notFound() }
            return SchemeReply(status: 200, headers: ["Content-Type": "\(mime); charset=utf-8", "Content-Security-Policy": ReaderSecurity.readerCSP,
                                                      "X-Content-Type-Options": "nosniff", "Cache-Control": "no-store"], body: body)
        case "file":
            guard let path = grants.path(for: String(url.path.dropFirst())),
                  let mime = images[(path as NSString).pathExtension.lowercased()],
                  let body = read(path, max: maxImageBytes) else { return notFound() }
            var h = ["Content-Type": mime, "X-Content-Type-Options": "nosniff", "Cache-Control": "no-store"]
            if mime == "image/svg+xml" { h["Content-Security-Policy"] = ReaderSecurity.svgCSP }
            return SchemeReply(status: 200, headers: h, body: body)
        default: return notFound()
        }
    }

    /// `wheelhouse-html://doc/<token>`: the granted file's bytes with the CSP as a response header.
    static func htmlReply(for url: URL, grants: FileGrants) -> SchemeReply {
        guard url.scheme == ReaderSecurity.htmlScheme, url.host == "doc",
              let path = grants.path(for: String(url.path.dropFirst())),
              let body = read(path, max: maxHTMLBytes) else { return notFound() }
        return SchemeReply(status: 200, headers: ["Content-Type": "text/html; charset=utf-8", "Content-Security-Policy": ReaderSecurity.htmlCSP,
                                                  "X-Content-Type-Options": "nosniff", "Cache-Control": "no-store"], body: body)
    }

    static func read(_ path: String, max: Int) -> Data? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int, size <= max else { return nil }
        return try? Data(contentsOf: URL(fileURLWithPath: path))
    }

    static func bundled(_ path: String) -> Data? {   // "vendor/x.js" -> Resources/web/vendor/x.js
        let ns = path as NSString, dir = ns.deletingLastPathComponent
        guard let u = Bundle.module.url(forResource: ns.lastPathComponent, withExtension: nil, subdirectory: dir.isEmpty ? "web" : "web/\(dir)") else { return nil }
        return try? Data(contentsOf: u)
    }
}

@MainActor final class SchemeHandler: NSObject, WKURLSchemeHandler {
    private let reply: (URL) -> SchemeReply
    init(_ reply: @escaping (URL) -> SchemeReply) { self.reply = reply }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else { urlSchemeTask.didFailWithError(URLError(.badURL)); return }
        let r = reply(url)
        guard let resp = HTTPURLResponse(url: url, statusCode: r.status, httpVersion: "HTTP/1.1", headerFields: r.headers) else {
            urlSchemeTask.didFailWithError(URLError(.badServerResponse)); return
        }
        urlSchemeTask.didReceive(resp); urlSchemeTask.didReceive(r.body); urlSchemeTask.didFinish()   // synchronous: nothing to cancel in stop
    }
    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
}
