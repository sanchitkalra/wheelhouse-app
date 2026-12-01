import AppKit

/// Keeps terminal views alive across tab switches / layout changes, one per id.
@MainActor
public final class TerminalHost {
    private var views: [String: TerminalSurfaceView] = [:]
    /// M6: set once by the app; the host forwards per-surface link events to it.
    public weak var linkHandler: (any TerminalLinkHandling)?
    public init() {}

    /// Existing view for `id`, else a new one built from `launch()`.
    public func surface(for id: String, launch: () -> TerminalLaunch) -> TerminalSurfaceView {
        if let v = views[id] { return v }
        let v = TerminalSurfaceView(launch())
        v.onOpenLink = { [weak self] link in self?.linkHandler?.terminalDidActivateLink(link, in: id) }
        v.linkHandlerIsLive = { [weak self] in self?.linkHandler != nil }
        v.onHoverLink = { [weak self] raw in self?.linkHandler?.terminalHoverLinkChanged(raw, in: id) }
        views[id] = v
        return v
    }
    public func existing(_ id: String) -> TerminalSurfaceView? { views[id] }
    /// Id of the terminal that is the window's first responder.
    public func focusedID() -> String? { views.first { $0.value.window?.firstResponder === $0.value }?.key }
    /// Drops the view (frees the surface and kills its child).
    public func release(_ id: String) { views[id] = nil }
    /// Re-themes every terminal (appearance change).
    public func apply(theme: TerminalTheme) { GhosttyRuntime.shared.update(theme: theme) }
}
