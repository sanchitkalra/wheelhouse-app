import Foundation
import HelmReader
import HelmTerminal

// M6 extension points (owner C). Stubs only.
extension ShellModel {
    /// The project's reader model, created on first use from `readerServices`. TODO(owner C).
    public func readerModel(forProject id: String) -> ReaderModel {
        if let m = readerModels[id] { return m }
        let m = readerServices.makeModel()
        readerModels[id] = m
        return m
    }
    /// ⌘⇧O, ⇧⌘], ⇧⌘[, ⇧⌘D. TODO(owner C): outline / tab cycling / diff toggle with their enabling rules (m6 7.5).
    func performReader(_ s: AppShortcut) {}
    /// Where a relative terminal link resolves: the session's cwd for an agent pane, the dock's start cwd for a dock shell. TODO(owner C).
    func linkCwd(for terminalID: String) -> String? { nil }
}

extension ShellModel: TerminalLinkHandling {
    /// m6 2.2. TODO(owner C): LinkResolver -> URLOpening / reader.open + reveal.
    public func terminalDidActivateLink(_ link: TerminalLink, in terminalID: String) {}
    public func terminalHoverLinkChanged(_ raw: String?, in terminalID: String) {}
}
