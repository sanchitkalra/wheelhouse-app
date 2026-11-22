import Foundation
import AppKit
import os
import HelmIPC
import HelmShell

private let log = Logger(subsystem: "app.helm", category: "helmd")

/// Runs the bundled helmd as a child (restarted if it dies) and subscribes to its pushes. Never touches the main thread's time.
final class DaemonSupervisor: @unchecked Sendable {
    private let helmd: String, env: [String: String], socket: String
    private let onRefresh: @Sendable () -> Void
    private let onHook: @Sendable (String?) -> Void
    private let lock = NSLock()
    private var proc: Process?, conn: Connection?, stopped = false

    init(helmd: String, db: String, socket: String, onRefresh: @escaping @Sendable () -> Void, onHook: @escaping @Sendable (String?) -> Void) {
        self.helmd = helmd; self.socket = socket; self.onRefresh = onRefresh; self.onHook = onHook
        var e = ProcessInfo.processInfo.environment
        e["HELM_PARENT_PID"] = String(getpid())
        e["HELM_DB"] = db; e["HELM_SOCKET"] = socket
        env = e
    }

    func start() {
        Thread.detachNewThread { [self] in superviseProcess() }
        Thread.detachNewThread { [self] in subscribeLoop() }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [self] _ in stop() }
    }

    func stop() {
        lock.lock(); stopped = true; let p = proc, c = conn; lock.unlock()
        c?.close()
        if let p, p.isRunning {   // SIGTERM: helmd unlinks its socket; never hang quit on a stuck daemon
            p.terminate()
            let deadline = Date().addingTimeInterval(2)
            while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
    }
    private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }

    private func superviseProcess() {
        while !isStopped {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: helmd); p.environment = env
            lock.lock(); proc = p; lock.unlock()
            do { try p.run(); p.waitUntilExit() } catch { log.error("cannot start helmd at \(self.helmd, privacy: .public): \(error.localizedDescription, privacy: .public)") }
            if !isStopped { log.error("helmd exited; restarting"); Thread.sleep(forTimeInterval: 1) }
        }
    }

    /// Reconnects every ~1 s (helmd needs up to 1 s to listen, and may restart). Every push refreshes the UI.
    private func subscribeLoop() {
        while !isStopped {
            if let c = try? Client.connect(path: socket) {
                lock.lock(); conn = c; lock.unlock()
                c.send(Message(type: .subscribe))
                onRefresh()   // catch up on anything missed while disconnected
                while let m = c.receive() { if m.type == .stateChanged { onHook(m.sessionId); onRefresh() } }
                c.close()
            }
            Thread.sleep(forTimeInterval: 1)
        }
    }
}
