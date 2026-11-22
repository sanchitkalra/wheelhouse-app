import SwiftUI
import HelmTerminal

/// Hosts an existing terminal view (kept alive by TerminalHost) inside SwiftUI.
struct HostedTerminal: NSViewRepresentable {
    let view: TerminalSurfaceView?
    func makeNSView(context: Context) -> NSView { view ?? NSView() }
    func updateNSView(_ v: NSView, context: Context) {}
}

/// Real backend: ghostty surfaces via TerminalHost. Agent surfaces are created at start; dock shells lazily when first shown.
@MainActor final class HostBackend: TerminalBackend {
    let host: TerminalHost
    init(host: TerminalHost = TerminalHost()) { self.host = host }

    func start(id: String, launch: TerminalLaunch, onExit: @escaping (Int32?) -> Void) {
        let v = host.surface(for: id) { launch }
        v.onChildExit = { onExit($0) }
        v.onExit = { onExit(nil) }
    }
    /// Deferred one hop: release is usually reached from inside the surface's own exit callback.
    func release(id: String) { DispatchQueue.main.async { [host] in host.release(id) } }
    func focusedID() -> String? { host.focusedID() }
    func focus(id: String) { host.existing(id)?.focusTerminal() }
    func terminalView(id: String) -> AnyView { AnyView(HostedTerminal(view: host.existing(id)).id(id)) }
    func shellView(id: String, cwd: String?) -> AnyView {
        AnyView(HostedTerminal(view: host.surface(for: id) { TerminalLaunch(command: nil, cwd: cwd) }).id(id))
    }
}
