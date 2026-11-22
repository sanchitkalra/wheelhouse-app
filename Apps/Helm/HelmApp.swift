import SwiftUI
import HelmTerminal
import HelmIPC

enum AppInfo { static let name = "Helm" } // single constant for the working name

/// Spike-only state: proves app-level shortcuts win over a focused terminal.
@MainActor @Observable final class SpikeState {
    var panes = Int(ProcessInfo.processInfo.environment["HELM_SPIKE_PANES"] ?? "") ?? 1
    var hits: [String: Int] = [:]
    var states: [String: String] = [:]   // sessionId -> state, pushed by helmd
    var pending: [String: String] = [:]  // approvalId -> command
    private var conn: Connection?
    func connect() { // spike: retry loop on a background thread; the UI only ever reads pushed state
        Thread.detachNewThread { [weak self] in
            while true {
                if let c = try? Client.connect(), c.send(Message(type: .subscribe)) {
                    while let m = c.receive() {
                        DispatchQueue.main.async { self?.apply(m) }
                    }
                }
                Thread.sleep(forTimeInterval: 1)
            }
        }
    }
    private func apply(_ m: Message) {
        switch m.type {
        case .stateChanged: if let id = m.sessionId, let st = m.state { states[id] = st.rawValue }
        case .approvalPending: if let id = m.approvalId { pending[id] = m.command ?? "" }
        case .approvalResolved: if let id = m.approvalId { pending[id] = nil }
        default: break
        }
    }
    func hit(_ k: String) {
        hits[k, default: 0] += 1
        if let p = ProcessInfo.processInfo.environment["HELM_SPIKE_LOG"] { // spike: lets scripts observe app-level shortcuts
            if let h = FileHandle(forWritingAtPath: p) ?? { FileManager.default.createFile(atPath: p, contents: nil); return FileHandle(forWritingAtPath: p) }() {
                h.seekToEndOfFile(); h.write(Data("\(k)\n".utf8)); try? h.close()
            }
        }
    }
}

@main
struct HelmApp: App {
    @State private var spike = SpikeState()
    var body: some Scene {
        WindowGroup(AppInfo.name) { SpikeView(spike: spike).onAppear { spike.connect() } }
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
            HStack {
                ForEach(spike.states.sorted { $0.key < $1.key }, id: \.key) { id, st in
                    Label("\(id.prefix(6)) \(st)", systemImage: st == "waiting" ? "diamond.fill" : st == "working" ? "circle.fill" : st == "done" ? "checkmark" : st == "error" ? "xmark" : "circle")
                        .foregroundStyle(st == "waiting" ? .purple : st == "working" ? .green : st == "error" ? .red : .secondary)
                }
                ForEach(spike.pending.sorted { $0.key < $1.key }, id: \.key) { _, c in Text("⌘↩ approve? \(c)").foregroundStyle(.purple) }
            }.font(.caption.monospaced()).padding(.top, 4)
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
