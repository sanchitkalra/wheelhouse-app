import SwiftUI
import os
import HelmCore
import HelmShell
import HelmUI

enum AppInfo { static let name = "Helm" } // single constant for the working name

private let log = Logger(subsystem: "app.helm", category: "app")

@main
struct HelmApp: App {
    @State private var model: ShellModel

    init() {
        let m = ShellModel()
        do { m.attach(store: try HelmStore(path: Self.dbPath())) }   // attach once, here
        catch { log.error("could not open store: \(error.localizedDescription, privacy: .public)") }   // app keeps running, empty
        _model = State(initialValue: m)
    }

    /// HELM_DB overrides; Debug builds use a separate file so sample data never touches the real DB.
    private static func dbPath() -> String {
        if let p = ProcessInfo.processInfo.environment["HELM_DB"], !p.isEmpty { return p }
        #if DEBUG
        return URL(fileURLWithPath: HelmStore.defaultPath()).deletingLastPathComponent().appendingPathComponent("helm-debug.sqlite").path
        #else
        return HelmStore.defaultPath()
        #endif
    }

    var body: some Scene {
        WindowGroup(AppInfo.name) {
            RootShell(model: model)
                .helmTheme()
                .frame(minWidth: 960, minHeight: 600)
                .ignoresSafeArea(.container, edges: .top) // custom title bar sits beside the traffic lights, not below them
                .background(WindowChrome(model: model))
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands {
            ShellCommands(model: model)
            #if DEBUG
            CommandMenu("Debug") {
                Button("Load sample data") { model.loadSampleData() }
            }
            #endif
        }
    }
}

/// Keeps the traffic lights over the custom title bar. Dragging is handled by the title bar view itself.
struct WindowChrome: NSViewRepresentable {
    let model: ShellModel
    private final class V: NSView {
        var model: ShellModel?
        override func viewDidMoveToWindow() {
            guard let w = window else { return }
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.styleMask.insert(.fullSizeContentView)
            sync()
            for n in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(sync), name: n, object: w)
            }
        }
        @objc func sync() { model?.isFullScreen = window?.styleMask.contains(.fullScreen) ?? false }
    }
    func makeNSView(context: Context) -> NSView { let v = V(); v.model = model; return v }
    func updateNSView(_ v: NSView, context: Context) {}
}
