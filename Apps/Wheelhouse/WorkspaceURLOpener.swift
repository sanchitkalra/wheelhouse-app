import AppKit
import WheelhouseReader

/// The only place Wheelhouse hands a URL or file to another app, and only from a user click (contract R11).
/// Executables are revealed, never opened: `DefaultAppPolicy` decides before a call reaches `openInDefaultApp`.
struct WorkspaceURLOpener: URLOpening {
    @MainActor func openInBrowser(_ u: URL) { NSWorkspace.shared.open(u) }
    @MainActor func openInDefaultApp(_ path: String) { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
    @MainActor func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
}
