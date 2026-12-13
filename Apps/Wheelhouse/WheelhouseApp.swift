import SwiftUI
import os
import WheelhouseCore
import WheelhouseIPC
import WheelhouseReader
import WheelhouseShell
import WheelhouseUI

enum AppInfo { static let name = "Wheelhouse" } // single constant for the working name

private let log = Logger(subsystem: "app.wheelhouse", category: "app")

@main
struct WheelhouseApp: App {
    @State private var model: ShellModel
    private let supervisor: DaemonSupervisor

    init() {
        // Launched from inside a Claude Code session, we inherit its markers; children would then skip saving transcripts.
        for k in ProcessInfo.processInfo.environment.keys where k == "CLAUDECODE" || k == "CLAUDE_PID" || k.hasPrefix("CLAUDE_CODE_") {
            unsetenv(k)   // user-set config like CLAUDE_CONFIG_DIR stays
        }
        let m = ShellModel()
        m.readerServices = ReaderServices(grants: FileGrants(), probe: FileManagerProbe(), loader: ReaderFileLoader(), watcher: FSEventsWatcher(),
                                          diffs: GitDiffProvider(), urls: WorkspaceURLOpener())   // real services; tests and snapshots keep the inert fakes
        let db = Self.dbPath(), socket = Self.socketPath()
        #if DEBUG
        if let seed = ProcessInfo.processInfo.environment["WHEELHOUSE_UITEST_SEED"], !seed.isEmpty, let store = try? WheelhouseStore(path: db) { UITestSeed.apply(seed, to: store) }
        #endif
        do { m.attach(store: try WheelhouseStore(path: db), git: ProcessGitWorktree(), pullRequests: GhPullRequestSource(), folderPicker: OpenPanelFolderPicker()) }   // attach once, here
        catch { log.error("could not open store: \(error.localizedDescription, privacy: .public)") }   // app keeps running, empty
        setenv("WHEELHOUSE_FAKE_AGENT", Helpers.path("fake-agent"), 0)   // FakeAgentAdapter reads it; an explicit env value wins
        setenv("WHEELHOUSE_HOOK", Helpers.path("wheelhouse-hook"), 0)   // fake-agent runs under `login -l` (argv[0] gets a "-"), so it cannot find wheelhouse-hook next to itself
        m.enableSessions(socketPath: socket)
        let wheelhoused = ProcessInfo.processInfo.environment["WHEELHOUSE_WHEELHOUSED"].flatMap { $0.isEmpty ? nil : $0 } ?? Helpers.path("wheelhoused")
        supervisor = DaemonSupervisor(wheelhoused: wheelhoused, db: db, socket: socket,
                                      onRefresh: { Task { @MainActor in m.refresh() } },
                                      onHook: { id in Task { @MainActor in m.manager?.noteHook(sessionId: id) } },
                                      onApproval: { e in DispatchQueue.main.async { MainActor.assumeIsolated { m.approvals.apply(e) } } })   // FIFO: reset/snapshot/resolved keep their order
        m.approvals.sender = supervisor
        m.updater = SparkleUpdater(model: m)
        m.commandBarPresenter = CommandBarPanelController(shell: m)   // pre-builds the ⌘K panel shortly after launch
        supervisor.start()
        #if DEBUG
        if let n = ProcessInfo.processInfo.environment["WHEELHOUSE_DEBUG_AUTOSTART"].flatMap(Int.init) {   // e2e: N fake-agent sessions in the first project
            for _ in 0..<max(0, min(n, 9)) { m.startSession(agent: .other) }
        }
        #endif
        _model = State(initialValue: m)
    }

    /// Debug builds use an app-support dir of their own (0700) so they never meet a release wheelhoused; WHEELHOUSE_SOCKET overrides.
    private static func socketPath() -> String {
        if let p = ProcessInfo.processInfo.environment["WHEELHOUSE_SOCKET"], !p.isEmpty { return p }
        #if DEBUG
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("Wheelhouse-debug", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir.appendingPathComponent("wheelhoused.sock").path
        #else
        return IPC.socketPath()
        #endif
    }

    /// WHEELHOUSE_DB overrides; Debug builds use a separate file so sample data never touches the real DB.
    private static func dbPath() -> String {
        if let p = ProcessInfo.processInfo.environment["WHEELHOUSE_DB"], !p.isEmpty { return p }
        #if DEBUG
        return URL(fileURLWithPath: WheelhouseStore.defaultPath()).deletingLastPathComponent().appendingPathComponent("wheelhouse-debug.sqlite").path
        #else
        return WheelhouseStore.defaultPath()
        #endif
    }

    var body: some Scene {
        WindowGroup(AppInfo.name) {
            RootShell(model: model)
                .wheelhouseTheme()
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
                Button("Remove sample data") { model.removeSampleData() }
                Button("Add project from folder…") {
                    Task { if let u = await OpenPanelFolderPicker().pickFolder(message: "Add project (no worktree)") { model.addProject(fromFolder: u) } }
                }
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
