import SwiftUI
import HelmCore
import HelmShell
import HelmUI

enum AppInfo { static let name = "Helm" } // single constant for the working name

@main
struct HelmApp: App {
    @State private var model = ShellModel()
    private let store: HelmStore?

    init() {
        let path = ProcessInfo.processInfo.environment["HELM_DB"].flatMap { $0.isEmpty ? nil : $0 } ?? HelmStore.defaultPath()
        store = try? HelmStore(path: path)
    }

    var body: some Scene {
        WindowGroup(AppInfo.name) {
            RootShell(model: model)
                .helmTheme()
                .frame(minWidth: 960, minHeight: 600)
                .background(WindowChrome())
                .onAppear { if let store { model.attach(store: store) } }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands {
            ShellCommands(model: model)
            CommandMenu("Debug") {
                Button("Load sample data") { model.loadSampleData() }
            }
        }
    }
}

/// Lets the custom 38px title bar drag the window and keeps the traffic lights over it.
struct WindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async {
            v.window?.isMovableByWindowBackground = true
            v.window?.titlebarAppearsTransparent = true
        }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}
}
