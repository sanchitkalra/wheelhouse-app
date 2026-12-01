import Foundation
import WheelhouseCore

/// Model <-> web view. The model never imports WebKit: it talks to a `ReaderBridge` (the real host or a fake).
extension ReaderModel {
    /// Makes this model the one the web view shows (one web view serves every project's model).
    public func attach(_ bridge: any ReaderBridge) {
        self.bridge = bridge
        bridge.onMessage = { [weak self] in self?.handle($0) }
        shown = nil
        showActive()
    }
    public func detach(_ bridge: any ReaderBridge) {
        guard self.bridge === bridge else { return }
        self.bridge = nil; shown = nil
    }

    /// Outline popover: scrolls the active markdown tab to a heading.
    public func scroll(toHeading id: String) {
        guard let tab = activeID else { return }
        bridge?.send(.scrollTo(ScrollTo(tabId: tab, headingId: id)))
    }

    /// `show`: a full render of the active tab (activation, mode change, first content). Consumes `pendingLine`.
    func showActive() {
        guard let bridge else { return }
        guard let tab = activeTab, let msg = Self.makeShow(tab, text: content?.id == tab.id ? content?.text : nil,
                                                          diff: diff?.id == tab.id ? diff?.value : nil, token: tokens[tab.id]) else {
            if shown != nil { shown = nil; bridge.send(.clear) }
            return
        }
        var show = msg
        if let line = tab.pendingLine { show.line = line; show.scrollY = nil; mutate(tab.id) { $0.pendingLine = nil } }
        else if tab.scrollY > 0 { show.scrollY = tab.scrollY }
        shown = (tab.id, tab.mode)
        bridge.send(.show(show))
    }

    /// Live reload: same tab, same mode keeps the scroll position; anything else is a full `show`.
    func updateActive() {
        guard let tab = activeTab, shown?.id == tab.id, shown?.mode == tab.mode, let bridge,
              let msg = Self.makeShow(tab, text: content?.id == tab.id ? content?.text : nil, diff: diff?.id == tab.id ? diff?.value : nil, token: tokens[tab.id])
        else { showActive(); return }
        bridge.send(.update(Update(tabId: tab.id, text: msg.text, diff: msg.diff)))
        if let line = tab.pendingLine { mutate(tab.id) { $0.pendingLine = nil }; bridge.send(.scrollTo(ScrollTo(tabId: tab.id, line: line))) }
    }

    /// nil = nothing for the web view to draw (notice, HTML preview, or content not loaded yet).
    static func makeShow(_ tab: ReaderTab, text: String?, diff: FileDiff?, token: AssetToken?) -> Show? {
        let title = (tab.path as NSString).lastPathComponent
        guard tab.load == .ready || tab.load == .deleted else { return nil }
        switch (tab.kind, tab.mode) {
        case (.image, _):
            return token.map { Show(tabId: tab.id, render: .image, title: title, assetURL: "wheelhouse-reader://file/\($0)") }
        case (.markdown, .content): return text.map { Show(tabId: tab.id, render: .markdown, title: title, text: $0) }
        case (.markdown, .source): return text.map { Show(tabId: tab.id, render: .code, title: title, text: $0, lang: "markdown") }
        case (.html, .source): return text.map { Show(tabId: tab.id, render: .code, title: title, text: $0, lang: "xml") }
        case (.html, .content): return nil   // HTMLPreviewView (JS off, own scheme); the shell mounts it
        case (.code(let lang), .content), (.code(let lang), .source): return text.map { Show(tabId: tab.id, render: .code, title: title, text: $0, lang: lang) }
        case (_, .diff): return diff.map { Show(tabId: tab.id, render: .diff, title: title, diff: $0) }
        default: return nil
        }
    }

    /// JS -> Swift. The bridge already validated shape and size; the model enforces "the active tab only".
    public func handle(_ m: WebMessage) {
        switch m {
        case .ready: break
        case .rendered(let id, let ms, let lines): log.event("rendered", tabID: id, bytes: lines, ms: ms)
        case .outline(let id, let items): if id == activeID { outline = items }
        case .scroll(let id, let y, let f): if id == activeID { recordScroll(tabID: id, y: y, fraction: f) }
        case .openLink(let id, let href): if id == activeID, let tab = tab(id) { openLink(href, from: tab) }
        case .imageFailed(let id): if tab(id) != nil { mutate(id) { $0.load = .failed(.binary) } }
        case .error(let id, let code):
            log.event("error", tabID: id, kind: String(code.filter(\.isLetter).prefix(24)))
            if tab(id) != nil { mutate(id) { $0.load = .failed(.unreadable) } }
        }
    }

    /// A link inside the document: relative to the document's directory (rule 3.2.6), `#fragment`-only links never reach here.
    public func openLink(_ href: String, inTab id: String) { if let tab = tab(id) { openLink(href, from: tab) } }
    func openLink(_ href: String, from tab: ReaderTab) {
        let target = LinkResolver.resolve(Self.strippingAnchor(href), cwd: (tab.path as NSString).deletingLastPathComponent, home: home, files: probe)
        switch target {
        case .web(let url): urls.openInBrowser(url)
        case .file: open(target, origin: .readerLink, worktree: worktrees[tab.id])
        case .ignored: break
        }
    }
    /// Keeps only `#L<line>[C<col>]` fragments (the resolver understands those); heading fragments are dropped.
    static func strippingAnchor(_ href: String) -> String {
        guard let hash = href.firstIndex(of: "#") else { return href }
        let frag = href[href.index(after: hash)...]
        let isLine = frag.hasPrefix("L") && frag.dropFirst().allSatisfy { $0.isNumber || $0 == "C" } && frag.count > 1
        return isLine ? href : String(href[..<hash])
    }
}
