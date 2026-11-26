import Foundation

public struct ExternalRef: Equatable, Sendable {
    public enum Kind: String, Sendable { case script, stylesheet, image, frame, media, font, `import`, form, metaRefresh }
    public var kind: Kind
    public var target: String
    public init(kind: Kind, target: String) { self.kind = kind; self.target = target }
}

public struct HTMLReport: Equatable, Sendable {
    public var needsScript: Bool
    public var externalRefs: [ExternalRef]
    public var inlineScriptCount: Int
    public init(needsScript: Bool = false, externalRefs: [ExternalRef] = [], inlineScriptCount: Int = 0) {
        self.needsScript = needsScript; self.externalRefs = externalRefs; self.inlineScriptCount = inlineScriptCount
    }
    /// Drives the notice bar (contract 6.4).
    public var isClean: Bool { !needsScript && externalRefs.isEmpty && inlineScriptCount == 0 }
}

public enum HTMLScan {
    /// Contract 6.4. Tolerant tag tokenizer (comments stripped, script bodies skipped, `<style>` bodies and `style=` scanned for url()/@import).
    public static func analyze(_ source: String) -> HTMLReport {
        var report = HTMLReport()
        let text = source.replacingOccurrences(of: "(?s)<!--.*?-->", with: "", options: .regularExpression)
        let ns = text as NSString
        var pos = 0
        while pos < ns.length {
            let range = NSRange(location: pos, length: ns.length - pos)
            guard let m = tagRE.matches(in: text, range: range, first: true).first else { break }
            let name = ns.substring(with: m.range(at: 1)).lowercased(), attrs = parseAttributes(ns.substring(with: m.range(at: 2)))
            pos = m.range.location + m.range.length
            if name == "script" || name == "style" {   // raw-text elements: the body is not markup
                let close = ns.range(of: "</\(name)", options: .caseInsensitive, range: NSRange(location: pos, length: ns.length - pos))
                let end = close.location == NSNotFound ? ns.length : close.location
                if name == "style" { cssRefs(ns.substring(with: NSRange(location: pos, length: end - pos)), into: &report) }
                pos = end
            }
            visit(name, attrs, into: &report)
            if name == "script", attrs["src"] == nil { report.inlineScriptCount += 1; report.needsScript = true }
        }
        return report
    }

    private static let tagRE = Rx(#"<\s*([a-zA-Z][a-zA-Z0-9]*)((?:[^>"']|"[^"]*"|'[^']*')*)>"#, [.dotMatchesLineSeparators])
    private static let attrRE = Rx(#"([^\s"'<>/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?"#, [.dotMatchesLineSeparators])
    private static let urlRE = Rx(#"url\(\s*(?:"([^"]*)"|'([^']*)'|([^)\s]*))\s*\)"#, [.caseInsensitive])
    private static let importRE = Rx(#"@import\s+(?:url\(\s*)?(?:"([^"]*)"|'([^']*)')"#, [.caseInsensitive])

    private static func parseAttributes(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        let ns = s as NSString
        for m in attrRE.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let key = ns.substring(with: m.range(at: 1)).lowercased()
            let value = (2...4).map { m.range(at: $0) }.first { $0.location != NSNotFound }.map { ns.substring(with: $0) } ?? ""
            if out[key] == nil { out[key] = value }
        }
        return out
    }

    static func isExternal(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !(t.isEmpty || t.hasPrefix("data:") || t.hasPrefix("#") || t.hasPrefix("about:"))
    }
    private static func add(_ kind: ExternalRef.Kind, _ target: String?, into r: inout HTMLReport) {
        if let target, isExternal(target) { r.externalRefs.append(ExternalRef(kind: kind, target: target.trimmingCharacters(in: .whitespacesAndNewlines))) }
    }
    /// Candidates are whitespace-separated (a `data:` URL contains a comma but no space); descriptors (`2x`, `640w`) are skipped.
    private static func srcset(_ v: String?, into r: inout HTMLReport) {
        for token in (v ?? "").split(whereSeparator: \.isWhitespace) {
            let t = token.trimmingCharacters(in: CharacterSet(charactersIn: ","))
            if t.isEmpty || t.range(of: #"^\d+(\.\d+)?[wx]$"#, options: .regularExpression) != nil { continue }
            add(.image, t, into: &r)
        }
    }
    private static func cssRefs(_ css: String, into r: inout HTMLReport) {
        let ns = css as NSString
        func hits(_ re: Rx, _ kind: ExternalRef.Kind, _ groups: [Int], _ r: inout HTMLReport) {
            for m in re.matches(in: css, range: NSRange(location: 0, length: ns.length)) {
                let g = groups.map { m.range(at: $0) }.first { $0.location != NSNotFound && $0.length > 0 }
                add(kind, g.map { ns.substring(with: $0) }, into: &r)
            }
        }
        hits(importRE, .import, [1, 2], &r)
        let before = r.externalRefs.count
        hits(urlRE, .image, [1, 2, 3], &r)
        // `@import url(x)` is matched by both patterns: keep it once, as an import.
        let imports = Set(r.externalRefs.filter { $0.kind == .import }.map(\.target))
        r.externalRefs = Array(r.externalRefs[..<before]) + r.externalRefs[before...].filter { !imports.contains($0.target) }
    }

    private static func visit(_ name: String, _ a: [String: String], into r: inout HTMLReport) {
        if a.keys.contains(where: { $0.hasPrefix("on") && $0.count > 2 }) { r.needsScript = true }
        if let style = a["style"] { cssRefs(style, into: &r) }
        switch name {
        case "script": add(.script, a["src"], into: &r); if a["src"] != nil { r.needsScript = true }
        case "link":
            let rel = (a["rel"] ?? "").lowercased()
            if rel.contains("stylesheet") { add(.stylesheet, a["href"], into: &r) }
            else if ["preload", "prefetch", "modulepreload", "preconnect", "dns-prefetch", "prerender"].contains(where: rel.contains) {
                let kind: ExternalRef.Kind = switch (a["as"] ?? "").lowercased() { case "script": .script; case "font": .font; case "image": .image; default: .stylesheet }
                add(kind, a["href"], into: &r)
            } else if rel.contains("icon") { add(.image, a["href"], into: &r) }
        case "img": add(.image, a["src"], into: &r); srcset(a["srcset"], into: &r)
        case "source": add(.media, a["src"], into: &r); srcset(a["srcset"], into: &r)
        case "input": if (a["type"] ?? "").lowercased() == "image" { add(.image, a["src"], into: &r) }
        case "iframe", "frame", "embed": add(.frame, a["src"], into: &r)
        case "object": add(.frame, a["data"], into: &r)
        case "video", "audio": add(.media, a["src"], into: &r); add(.image, a["poster"], into: &r)
        case "track": add(.media, a["src"], into: &r)
        case "form": add(.form, a["action"], into: &r)
        case "meta":
            if (a["http-equiv"] ?? "").lowercased() == "refresh" { r.externalRefs.append(ExternalRef(kind: .metaRefresh, target: a["content"] ?? "")) }
        default: break
        }
    }
}

/// Non-throwing regex wrapper: a pattern that fails to compile matches nothing (the patterns above are constants and valid).
struct Rx: Sendable {
    private let re: NSRegularExpression?
    init(_ pattern: String, _ options: NSRegularExpression.Options = []) { re = try? NSRegularExpression(pattern: pattern, options: options) }
    func matches(in s: String, range: NSRange, first: Bool = false) -> [NSTextCheckingResult] {
        if first { return re?.firstMatch(in: s, range: range).map { [$0] } ?? [] }
        return re?.matches(in: s, range: range) ?? []
    }
}
