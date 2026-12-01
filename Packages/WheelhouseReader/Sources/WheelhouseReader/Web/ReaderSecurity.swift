import Foundation
import WebKit

/// Pure, unit-testable builders for the no-network layers of contract 6.1 (CSP header, content rule list, navigation policy).
public enum ReaderSecurity {
    public static let readerScheme = "wheelhouse-reader", htmlScheme = "wheelhouse-html"
    public static let readerURL = URL(string: "wheelhouse-reader://app/reader.html") ?? URL(fileURLWithPath: "/")   // literal parses; fallback is never used

    /// Layer 1: sent as a response header by the scheme handlers, so a document cannot pre-empt it with `<meta>`.
    public static let readerCSP = "default-src 'none'; script-src wheelhouse-reader://app; style-src wheelhouse-reader://app 'unsafe-inline'; img-src wheelhouse-reader://file; font-src wheelhouse-reader://app; connect-src 'none'; frame-src 'none'; form-action 'none'; base-uri 'none'"
    public static let htmlCSP = "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; form-action 'none'; base-uri 'none'; frame-src 'none'"
    public static let svgCSP = "sandbox"

    /// Layer 3: block every load whose scheme is not ours / about / data (http, https, ws, wss, ftp, file all fall in the first rule).
    /// (WebKit's rule regex has no alternation groups, hence one allow rule per scheme.)
    public static let allowedSchemes = ["wheelhouse-reader", "wheelhouse-html", "about", "data"]
    public static var contentRuleListJSON: String {
        let allow = allowedSchemes.map { #"{"trigger":{"url-filter":"^\#($0):"},"action":{"type":"ignore-previous-rules"}}"# }
        return "[" + (#"{"trigger":{"url-filter":".*"},"action":{"type":"block"}}"# + "," + allow.joined(separator: ",")) + "]"
    }
    public static let ruleListID = "wheelhouse-no-network"

    /// Compiles once per process; nil = compilation failed (callers then refuse to load anything: fail closed).
    @MainActor public static func compiledRuleList() async -> WKContentRuleList? {
        if let c = cachedRules { return c }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wheelhouse-reader-rules", isDirectory: true)
        let store = WKContentRuleListStore(url: dir) ?? WKContentRuleListStore.default()
        let list = try? await store?.compileContentRuleList(forIdentifier: ruleListID, encodedContentRuleList: contentRuleListJSON)
        cachedRules = list
        return list
    }
    @MainActor private static var cachedRules: WKContentRuleList?

    // MARK: Layer 4, navigation policy
    public enum NavType: Equatable, Sendable { case linkActivated, formSubmitted, reload, backForward, other }
    public enum NavDecision: Equatable, Sendable { case allow, cancel, openLink(String) }

    /// Allow only the initial load of `document` (and fragment-only changes within it); everything else is cancelled.
    /// A link activation becomes `.openLink(href)`: absolute URLs verbatim, `wheelhouse-html://doc/<token>/<rel>` as the relative `<rel>`.
    public static func decide(url: URL?, type: NavType, isMainFrame: Bool, document: URL?) -> NavDecision {
        guard let url else { return .cancel }
        let sameDoc = document.map { strip($0) == strip(url) } ?? false
        if type == .linkActivated {
            if sameDoc && url.fragment != nil { return .allow }          // fragment-only: scroll in place
            return href(for: url).map(NavDecision.openLink) ?? .cancel
        }
        guard isMainFrame, sameDoc, type == .other || type == .reload else { return .cancel }
        return .allow
    }
    private static func strip(_ u: URL) -> String { var c = URLComponents(url: u, resolvingAgainstBaseURL: false); c?.fragment = nil; return c?.string ?? u.absoluteString }
    static func href(for url: URL) -> String? {
        guard url.scheme == htmlScheme else { return url.absoluteString }
        let rel = String(url.path.drop(while: { $0 == "/" }))
        guard !rel.isEmpty else { return nil }
        return url.fragment.map { "\(rel)#\($0)" } ?? rel
    }

    /// Settings shared by both web views: ephemeral storage, no autoplay, no scripted windows.
    @MainActor public static func lockedConfiguration() -> WKWebViewConfiguration {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.mediaTypesRequiringUserActionForPlayback = .all
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = false
        return cfg
    }
}

extension ReaderSecurity.NavType {
    init(_ t: WKNavigationType) {
        switch t {
        case .linkActivated: self = .linkActivated
        case .formSubmitted, .formResubmitted: self = .formSubmitted
        case .reload: self = .reload
        case .backForward: self = .backForward
        default: self = .other
        }
    }
}
