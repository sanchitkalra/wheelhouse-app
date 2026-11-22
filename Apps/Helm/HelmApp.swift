import SwiftUI
import HelmTerminal

enum AppInfo { static let name = "Helm" } // single constant for the working name

/// Spike-only state: proves app-level shortcuts win over a focused terminal.
@MainActor @Observable final class SpikeState {
    var panes = 1
    var hits: [String: Int] = [:]
    func hit(_ k: String) { hits[k, default: 0] += 1 }
}

@main
struct HelmApp: App {
    @State private var spike = SpikeState()
    var body: some Scene {
        WindowGroup(AppInfo.name) { SpikeView(spike: spike) }
            .commands {
                CommandMenu("Spike") {
                    Button("Command bar") { spike.hit("⌘K") }.keyboardShortcut("k")
                    Button("Toggle dock") { spike.hit("⌘J") }.keyboardShortcut("j")
                    Button("Toggle sidebar") { spike.hit("⌘B") }.keyboardShortcut("b")
                    Button("1 pane") { spike.panes = 1 }.keyboardShortcut("1", modifiers: [.command, .option])
                    Button("6 panes") { spike.panes = 6 }.keyboardShortcut("6", modifiers: [.command, .option])
                }
            }
    }
}

struct SpikeView: View {
    let spike: SpikeState
    private var launch: TerminalLaunch {
        let env = ProcessInfo.processInfo.environment
        return TerminalLaunch(command: env["HELM_SPIKE_CMD"], cwd: env["HELM_SPIKE_CWD"] ?? NSHomeDirectory(),
                              env: ["HELM_SESSION_ID": UUID().uuidString])
    }
    var body: some View {
        VStack(spacing: 0) {
            Text("app shortcuts seen: " + spike.hits.sorted { $0.key < $1.key }.map { "\($0.key)×\($0.value)" }.joined(separator: "  "))
                .font(.caption.monospaced()).padding(4)
            let cols = spike.panes > 1 ? 3 : 1
            Grid(horizontalSpacing: 1, verticalSpacing: 1) {
                ForEach(0..<((spike.panes + cols - 1) / cols), id: \.self) { r in
                    GridRow {
                        ForEach(0..<cols, id: \.self) { c in
                            if r * cols + c < spike.panes { TerminalView(launch).id(r * cols + c) }
                        }
                    }
                }
            }
        }.frame(minWidth: 900, minHeight: 600)
    }
}
