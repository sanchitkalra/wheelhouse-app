import Foundation
import AppKit
import os
import WheelhouseIPC
import WheelhouseShell

private let log = Logger(subsystem: "app.wheelhouse", category: "wheelhoused")

/// Runs the bundled wheelhoused as a child (restarted if it dies) and subscribes to its pushes. Never touches the main thread's time.
final class DaemonSupervisor: @unchecked Sendable {
    private let wheelhoused: String, env: [String: String], socket: String
    private let onRefresh: @Sendable () -> Void
    private let onHook: @Sendable (String?) -> Void
    private let onApproval: @Sendable (ApprovalEvent) -> Void
    private let lock = NSLock()
    private var proc: Process?, conn: Connection?, stopped = false

    init(wheelhoused: String, db: String, socket: String, onRefresh: @escaping @Sendable () -> Void, onHook: @escaping @Sendable (String?) -> Void,
         onApproval: @escaping @Sendable (ApprovalEvent) -> Void = { _ in }) {
        self.wheelhoused = wheelhoused; self.socket = socket; self.onRefresh = onRefresh; self.onHook = onHook; self.onApproval = onApproval
        var e = ProcessInfo.processInfo.environment
        e["WHEELHOUSE_PARENT_PID"] = String(getpid())
        e["WHEELHOUSE_DB"] = db; e["WHEELHOUSE_SOCKET"] = socket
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
        if let p, p.isRunning {   // SIGTERM: wheelhoused unlinks its socket; never hang quit on a stuck daemon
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
            p.executableURL = URL(fileURLWithPath: wheelhoused); p.environment = env
            lock.lock(); proc = p; lock.unlock()
            do { try p.run(); p.waitUntilExit() } catch { log.error("cannot start wheelhoused at \(self.wheelhoused, privacy: .public): \(error.localizedDescription, privacy: .public)") }
            if !isStopped { log.error("wheelhoused exited; restarting"); Thread.sleep(forTimeInterval: 1) }
        }
    }

    /// Reconnects every ~1 s (wheelhoused needs up to 1 s to listen, and may restart). Every push refreshes the UI.
    private func subscribeLoop() {
        while !isStopped {
            if let c = try? Client.connect(path: socket) {
                lock.lock(); conn = c; lock.unlock()
                onApproval(.reset)   // before subscribing: the snapshot rebuilds the set (wheelhoused's pendings never survive a restart)
                c.send(Message(type: .subscribe))
                onRefresh()   // catch up on anything missed while disconnected
                while let m = c.receive() {
                    if m.type == .stateChanged { onHook(m.sessionId); onRefresh() }
                    else if let e = Self.approvalEvent(m) { onApproval(e) }
                }
                lock.lock(); conn = nil; lock.unlock()
                onApproval(.reset)   // disconnected: no control may outlive the daemon
                c.close()
            }
            Thread.sleep(forTimeInterval: 1)
        }
    }

    /// approvalPending / approvalResolved -> UI events. Incomplete pushes are dropped (never a control without the raw command).
    static func approvalEvent(_ m: Message) -> ApprovalEvent? {
        switch m.type {
        case .approvalPending:
            guard let id = m.approvalId, let sid = m.sessionId, let cmd = m.command, let exp = m.expiresAt else { return nil }
            return .pending(PendingApproval(id: id, sessionId: sid, tool: m.tool ?? "Bash", command: cmd, cwd: m.cwd, expiresAt: exp, shownAt: .distantPast))   // ApprovalCenter.apply stamps the real receipt time on the main actor
        case .approvalResolved:
            guard let id = m.approvalId else { return nil }
            return .resolved(id: id, allowed: m.decision == .allow, reason: m.reason)
        default: return nil
        }
    }
}

/// Approve echoes the exact raw command the user saw; wheelhoused refuses anything else (I3).
extension DaemonSupervisor: ApprovalSending {
    func sendApprove(approvalId: String, command: String) { send(Message(type: .approve, command: command, approvalId: approvalId)) }
    func sendDismiss(approvalId: String) { send(Message(type: .deny, approvalId: approvalId)) }
    private func send(_ m: Message) { lock.lock(); let c = conn; lock.unlock(); c?.send(m) }
}
