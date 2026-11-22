import Foundation
import HelmIPC
import HelmAgents

public struct DaemonConfig: Sendable {
    public var socketPath: String
    public var logPath: String?
    public var allowlistPath: String?
    public var approvalTimeout: TimeInterval

    public init(socketPath: String, logPath: String? = nil, allowlistPath: String? = nil, approvalTimeout: TimeInterval = 30) {
        self.socketPath = socketPath; self.logPath = logPath
        self.allowlistPath = allowlistPath; self.approvalTimeout = approvalTimeout
    }
    public static func fromEnv(_ e: [String: String] = ProcessInfo.processInfo.environment) -> DaemonConfig {
        DaemonConfig(socketPath: IPC.socketPath(e), logPath: e["HELM_LOG"], allowlistPath: e["HELM_ALLOWLIST"],
                     approvalTimeout: e["HELM_APPROVAL_TIMEOUT"].flatMap(Double.init) ?? 30)
    }
}

/// Exact-match allowlist: one command per line, no trimming, no globs, never prefix.
public func isAllowlisted(_ command: String, allowlist: String) -> Bool {
    allowlist.split(separator: "\n", omittingEmptySubsequences: true).contains { $0 == command[...] }
}

/// State a session moves to on an event (HELM_PLAN.md §6.2). nil = no change.
func nextState(_ e: AgentEvent) -> (SessionState, String?)? {
    switch e {
    case .sessionStarted: (.idle, nil)
    case .working: (.working, nil)
    case .needsPermission(let tool, let cmd, _): (.waiting, cmd.map { "\(tool): \($0)" } ?? tool)
    case .needsInput(let r): (.waiting, r)
    case .turnFinished: (.done, nil)
    case .fileEdited: nil
    case .sessionEnded(let err): (err ? .error : .idle, nil)
    }
}

/// Single writer of session state. All mutation under `lock`.
public final class Daemon: @unchecked Sendable {
    struct Pending { let id: String, sessionId: String, command: String, conn: Connection }
    private let config: DaemonConfig
    private var server: Server?
    private let lock = NSLock()
    private var states = [String: (SessionState, String?)]()
    private var subscribers = [String: Connection]()
    private var pending = [String: Pending]()
    private let adapter = ClaudeCodeAdapter()

    public init(config: DaemonConfig) { self.config = config }

    public func start() throws {
        let s = Server(path: config.socketPath,
                       handler: { [self] m, c in handle(m, c) },
                       onClose: { [self] c in lock.lock(); subscribers[c.id] = nil; lock.unlock() })
        try s.start()
        server = s
    }
    public func stop() { server?.stop() }

    public func state(of session: String) -> SessionState? { lock.lock(); defer { lock.unlock() }; return states[session]?.0 }

    func handle(_ m: Message, _ conn: Connection) {
        switch m.type {
        case .subscribe:
            lock.lock(); subscribers[conn.id] = conn
            let snap = states; let pend = Array(pending.values); lock.unlock()
            for (sid, st) in snap { conn.send(Message(type: .stateChanged, sessionId: sid, state: st.0, reason: st.1)) }
            for p in pend { conn.send(Message(type: .approvalPending, sessionId: p.sessionId, command: p.command, approvalId: p.id)) }
        case .event:
            guard let sid = m.sessionId, let payload = m.payload else { return }
            log(["type": "event", "sessionId": sid, "payload": payload])
            if let ev = try? adapter.parse(event: Data(payload.utf8)) { apply(ev, sid) }
        case .approvalRequest: approvalRequest(m, conn)
        case .approve: resolve(m.approvalId, allow: true)
        case .deny: resolve(m.approvalId, allow: false)
        default: break
        }
    }

    private func apply(_ ev: AgentEvent, _ sid: String) {
        guard let (st, reason) = nextState(ev) else { return }
        lock.lock()
        let old = states[sid]; states[sid] = (st, reason)
        let subs = Array(subscribers.values); lock.unlock()
        if old?.0 != st || old?.1 != reason {
            log(["type": "stateChanged", "sessionId": sid, "state": st.rawValue, "reason": reason ?? ""])
            subs.forEach { $0.send(Message(type: .stateChanged, sessionId: sid, state: st, reason: reason)) }
        }
    }

    private func approvalRequest(_ m: Message, _ conn: Connection) {
        guard let sid = m.sessionId else { conn.send(Message(type: .approvalDecision, decision: .fallThrough)); return }
        var tool = m.tool, command = m.command, cwd = m.cwd
        if let p = m.payload, let ev = try? adapter.parse(event: Data(p.utf8)),
           case .needsPermission(let t, let c, let w) = ev { tool = tool ?? t; command = command ?? c; cwd = cwd ?? w }
        log(["type": "approvalRequest", "sessionId": sid, "tool": tool ?? "", "command": command ?? ""])
        apply(.needsPermission(tool: tool ?? "unknown", command: command, cwd: cwd), sid)

        let list = config.allowlistPath.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? ""
        guard tool == "Bash", let command, isAllowlisted(command, allowlist: list) else {
            conn.send(Message(type: .approvalDecision, sessionId: sid, decision: .fallThrough)); return
        }
        let p = Pending(id: UUID().uuidString, sessionId: sid, command: command, conn: conn)
        lock.lock(); pending[p.id] = p; let subs = Array(subscribers.values); lock.unlock()
        subs.forEach { $0.send(Message(type: .approvalPending, sessionId: sid, command: command, approvalId: p.id)) }
        DispatchQueue.global().asyncAfter(deadline: .now() + config.approvalTimeout) { [self] in resolve(p.id, allow: false) }
    }

    /// Approve -> allow. Deny / timeout -> fallthrough (native prompt decides). No-op if already resolved.
    private func resolve(_ id: String?, allow: Bool) {
        guard let id else { return }
        lock.lock(); let p = pending.removeValue(forKey: id); let subs = Array(subscribers.values); lock.unlock()
        guard let p else { return }
        let d: Decision = allow ? .allow : .fallThrough
        p.conn.send(Message(type: .approvalDecision, sessionId: p.sessionId, approvalId: id, decision: d))
        log(["type": "approvalResolved", "sessionId": p.sessionId, "decision": d.rawValue])
        subs.forEach { $0.send(Message(type: .approvalResolved, sessionId: p.sessionId, approvalId: id, decision: d)) }
        if allow { apply(.working, p.sessionId) }
    }

    private func log(_ fields: [String: String]) {
        guard let path = config.logPath else { return }
        var f = fields; f["ts"] = ISO8601DateFormatter().string(from: Date())
        guard var data = try? JSONSerialization.data(withJSONObject: f, options: [.sortedKeys]) else { return }
        data.append(10)
        lock.lock(); defer { lock.unlock() }
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(data); try? h.close() }
    }
}
