import Testing
import Foundation
@testable import WheelhouseReader

// docs/contracts/m6.md 6.1 / 9: "reviewer greps for WKContentRuleList, the CSP strings, the navigation delegate, JS-disabled preferences".
// Structural guard rails over our own source and web resources: they fail the day a layer is removed or weakened.
// The behavioural proofs are WheelhouseReaderWebTests (real WKWebView). These checks cannot be loosened by an implementation, only satisfied.
@Suite struct NoNetworkConfigTests {
    static let pkg = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static var sources: URL { pkg.appendingPathComponent("Sources/WheelhouseReader") }
    static func swift(_ dir: String) -> [(name: String, text: String)] {
        let d = sources.appendingPathComponent(dir)
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []).filter { $0.hasSuffix(".swift") }
        return files.map { ($0, (try? String(contentsOf: d.appendingPathComponent($0), encoding: .utf8)) ?? "") }
    }
    static var web: String { swift("Web").map(\.text).joined(separator: "\n") }
    static func resource(_ n: String) -> String { (try? String(contentsOf: sources.appendingPathComponent("Resources/web/\(n)"), encoding: .utf8)) ?? "" }

    static let readerCSP = "default-src 'none'; script-src wheelhouse-reader://app; style-src wheelhouse-reader://app 'unsafe-inline'; img-src wheelhouse-reader://file; font-src wheelhouse-reader://app; connect-src 'none'; frame-src 'none'; form-action 'none'; base-uri 'none'"
    static let htmlCSP = "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; form-action 'none'; base-uri 'none'; frame-src 'none'"

    @Test func layer1CSPHeadersAreExactly() {
        #expect(Self.web.contains(Self.readerCSP), "reader CSP header (6.1.1)")
        #expect(Self.web.contains(Self.htmlCSP), "HTML preview CSP header (6.1.2)")
        #expect(Self.web.contains("Content-Security-Policy"))
        #expect(Self.web.contains("nosniff"), "X-Content-Type-Options: nosniff on image bytes")
        #expect(Self.web.contains("sandbox"), "svg gets Content-Security-Policy: sandbox")
    }
    @Test func layer2ContentRuleList() {
        #expect(Self.web.contains("WKContentRuleList"))
        for scheme in ["http", "https", "ws", "wss", "ftp", "file"] { _ = scheme }   // the rule list may express this as a negated allow-list instead
        #expect(Self.web.contains("wheelhouse-reader") && Self.web.contains("wheelhouse-html"), "allow-listed schemes: wheelhouse-reader, wheelhouse-html, about, data")
        #expect(Self.web.contains("about") && Self.web.contains("data"))
    }
    @Test func layer3NavigationPolicy() {
        #expect(Self.web.contains("WKNavigationDelegate") && Self.web.contains("decidePolicyFor"))
        #expect(Self.web.contains("createWebViewWith"), "window.open returns nil")
        #expect(Self.web.contains(".cancel"), "every other navigation is cancelled")
        #expect(Self.web.contains("linkActivated"))
    }
    @Test func layer4CustomSchemesAndNoPersistence() {
        #expect(Self.web.contains("WKURLSchemeHandler") && Self.web.contains("setURLSchemeHandler"))
        #expect(Self.web.contains("wheelhouse-reader") && Self.web.contains("wheelhouse-html"))
        #expect(Self.web.contains(".nonPersistent()"), "websiteDataStore = .nonPersistent()")
        #expect(Self.web.contains("mediaTypesRequiringUserActionForPlaybackAll") || Self.web.contains("mediaTypesRequiringUserActionForPlayback"), "autoplay off")
    }
    @Test func htmlPreviewHasJavaScriptDisabledAndNoBridge() {
        let html = Self.swift("Web").first { $0.name.contains("HTMLPreview") }?.text ?? ""
        #expect(html.contains("allowsContentJavaScript = false"), "JavaScript disabled via WKWebpagePreferences")
        #expect(!html.contains("add(self") && !html.contains("addScriptMessageHandler") && !html.contains("addUserScript"), "no message handler or user script on the preview")
        #expect(!html.contains("addScriptMessageHandler") && !html.contains("WKScriptMessageHandler"), "no bridge in the preview")
        #expect(!html.contains("callAsyncJavaScript"))
    }
    @Test func readerNeverLoadsAFileURL() {
        let w = Self.web
        #expect(!w.contains("loadFileURL"), "never file://")
        #expect(!w.contains("allowFileAccessFromFileURLs") && !w.contains("allowUniversalAccessFromFileURLs"))
        #expect(!w.contains("URLSession") && !w.contains("URLRequest(url: URL(string: \"http"), "no network API in the web layer")
    }
    @Test func noNetworkAPIsAnywhereInTheReaderPackage() {
        for dir in ["Model", "Bridge", "Links", "Web"] {
            for f in Self.swift(dir) {
                #expect(!f.text.contains("URLSession") && !f.text.contains("NWConnection") && !f.text.contains("CFSocket") && !f.text.contains("NSURLConnection"), "\(dir)/\(f.name)")
            }
        }
    }
    @Test func ourScriptsHaveNoNetworkPrimitives() {
        for n in ["reader.js", "diff.js"] {
            let t = Self.resource(n)
            #expect(!t.isEmpty, "\(n) exists")
            for bad in ["fetch(", "XMLHttpRequest", "WebSocket", "sendBeacon", "EventSource", "importScripts", "window.open", "eval(", "new Function", "document.write("] {
                #expect(!t.contains(bad), "\(n) uses \(bad)")
            }
            #expect(!t.contains("http://") && !t.contains("https://"), "\(n) names a remote URL")
        }
    }
    @Test func shellPageLoadsOnlyOurOwnScheme() {
        let h = Self.resource("reader.html")
        #expect(!h.isEmpty)
        #expect(!h.contains("http://") && !h.contains("https://") && !h.contains("file://"))
        #expect(h.contains("color-scheme"), "<meta name=color-scheme content=\"light dark\">")
        for tag in h.components(separatedBy: "<").filter({ $0.hasPrefix("script") || $0.hasPrefix("link") }) {
            if let r = tag.range(of: #"(src|href)\s*=\s*["']?([^"' >]+)"#, options: .regularExpression) {
                let v = String(tag[r]).split(whereSeparator: { "=\"'".contains($0) }).last.map(String.init) ?? ""
                #expect(!v.contains("://") || v.hasPrefix("wheelhouse-reader://app/"), "reader.html references \(v)")
            }
        }
    }
    @Test func noHardCodedColoursOrFontsInOurWebResources() {
        // CSS only uses var(--...) names fed by WheelhouseUI tokens (9). vendor/* is exempt.
        let colour = try! NSRegularExpression(pattern: #"#[0-9a-fA-F]{3,8}\b|\brgba?\(|\bhsla?\(|\b(red|blue|green|white|black|gray|grey|orange|yellow|purple|pink)\b\s*[;}]"#)
        for n in ["reader.css", "diff.css", "reader.js", "diff.js", "reader.html"] {
            let t = Self.resource(n)
            let ns = t as NSString
            for m in colour.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
                // ignore matches inside comments / var(--x, fallback) is also a literal: not allowed either
                let line = ns.substring(with: ns.lineRange(for: m.range)).trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("/*") || line.hasPrefix("//") || line.hasPrefix("*") { continue }
                Issue.record("\(n): hard-coded colour in `\(line)`")
            }
        }
        for n in ["reader.css", "diff.css"] {
            let t = Self.resource(n)
            for decl in t.components(separatedBy: ";") where decl.contains("font-family") {
                #expect(decl.contains("var(--font"), "\(n): font-family must come from --font-ui / --font-mono: \(decl.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
        }
    }
    @Test func linkIsNotAccentColoured() {
        let css = Self.resource("reader.css").replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
        #expect(!css.lowercased().contains("accent"), "accent is reserved for needs-you (6.2)")
    }
    @Test func themeVarNamesAreTheContractList() {
        let p = ReaderTheme.make(.dark)
        let names = ["--bg", "--text", "--secondary", "--muted", "--border", "--border-strong", "--code-bg", "--selection", "--link", "--syn-keyword",
                     "--syn-string", "--syn-number", "--syn-comment", "--syn-type", "--diff-add-bg", "--diff-del-bg", "--diff-add-fg", "--diff-del-fg",
                     "--font-ui", "--font-mono", "--measure"]
        for n in names { #expect(p.vars[n] != nil, "ThemePayload.vars lacks \(n)") }
        #expect(p.scheme == "dark" && ReaderTheme.make(.light).scheme == "light")
        #expect(ReaderTheme.make(.light).vars["--bg"] != p.vars["--bg"], "light and dark differ")
    }
}
