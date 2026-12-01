import Foundation
import WheelhouseIPC
import WheelhouseAgents
import CryptoKit

public struct DaemonConfig: Sendable {
    public var socketPath: String
    public var logPath: String?
    public var allowlistPath: String?
    /// Absolute hold time in seconds. `fromEnv` derives it from the hook's wait (see `hold(forHookTimeout:)`).
    public var approvalTimeout: TimeInterval

    public init(socketPath: String, logPath: String? = nil, allowlistPath: String? = nil, approvalTimeout: TimeInterval = 28) {
        self.socketPath = socketPath; self.logPath = logPath
        self.allowlistPath = allowlistPath; self.approvalTimeout = approvalTimeout
    }
    /// wheelhouse-hook waits T = clamp(WHEELHOUSE_APPROVAL_TIMEOUT, 0.1...35) (default 30); wheelhoused holds max(0.5, T - 2) so it always resolves first.
    public static func hold(forHookTimeout raw: String?) -> TimeInterval {
        let t = raw.flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } ?? 30
        return max(0.5, min(max(t, 0.1), 35) - 2)
    }
    /// With WHEELHOUSE_DB set the legacy WHEELHOUSE_ALLOWLIST is ignored (a stray env var must not widen the allowlist).
    public static func fromEnv(_ e: [String: String] = ProcessInfo.processInfo.environment) -> DaemonConfig {
        let db = !(e["WHEELHOUSE_DB"] ?? "").isEmpty
        return DaemonConfig(socketPath: IPC.socketPath(e), logPath: e["WHEELHOUSE_LOG"], allowlistPath: db ? nil : e["WHEELHOUSE_ALLOWLIST"],
                            approvalTimeout: hold(forHookTimeout: e["WHEELHOUSE_APPROVAL_TIMEOUT"]))
    }
}

/// Persistence hook (wheelhoused wires WheelhouseStore). Calls must not throw; implementations swallow/log errors.
/// Never pass command output or file contents: payloads are {"tool","command"} / {"file"} / {"reason"} only.
public extension SessionSink {
    func storedState(session: String) -> SessionState? { nil }
    func bindAgentSessionId(session: String, _ id: String, allowReplace: Bool) { setAgentSessionId(session: session, id) }
}

public protocol SessionSink: Sendable {
    func knows(session: String) -> Bool
    func setState(session: String, state: SessionState, reason: String?, at: Int)
    func recordEvent(session: String, kind: String, payloadJSON: String?, at: Int)
    func setAgentSessionId(session: String, _ id: String)
    /// A SessionStart carried `id`. Only the FIRST id binds a Wheelhouse session; a later one replaces it only when the same agent
    /// process continues under a new id (`/clear`, resume). A second `startup` is another claude process (e.g. `claude -p` run
    /// from a tool) that inherited WHEELHOUSE_SESSION_ID and must not hijack the tab. Default: always set (old behaviour).
    func bindAgentSessionId(session: String, _ id: String, allowReplace: Bool)
    /// Implementation sets the title only if it is still the default ("Claude Code …" / "Session …").
    func setTitleIfDefault(session: String, _ title: String)
    /// false = could not persist => the daemon falls through (no durable record, no approve control).
    func recordApproval(id: String, session: String, tool: String, command: String, cwd: String?, at: Int) -> Bool
    /// decision: "allow" | "deny" | "fallthrough".
    func resolveApproval(id: String, decision: String, at: Int)
    func expireUnresolvedApprovals(at: Int)
}
public extension SessionSink {
    func recordApproval(id: String, session: String, tool: String, command: String, cwd: String?, at: Int) -> Bool { true }
    func resolveApproval(id: String, decision: String, at: Int) {}
    func expireUnresolvedApprovals(at: Int) {}
}

/// First prompt line collapsed to one line, trimmed, <= 60 chars; nil if empty.
func promptTitle(_ prompt: String) -> String? {
    let t = prompt.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return t.isEmpty ? nil : String(t.prefix(60))
}

/// State a session moves to on an event (WHEELHOUSE_PLAN.md §6.2). nil = no change.
func nextState(_ e: AgentEvent) -> (SessionState, String?)? {
    switch e {
    case .sessionStarted: (.idle, nil)
    case .working: (.working, nil)
    case .needsPermission(let tool, let cmd, _): (.waiting, "Permission · \(cmd ?? tool)")
    case .needsInput(let r): (.waiting, r.map { "Asked: \($0.prefix(120))" })
    case .turnFinished: (.done, nil)
    case .fileEdited: nil
    case .sessionEnded(let err): (err ? .error : .idle, nil)
    }
}

/// Single writer of session state. All mutation under `lock`. Approval flow: Daemon+Approvals.swift.
public final class Daemon: @unchecked Sendable {
    struct Pending { let id: String, sessionId: String, tool: String, command: String, cwd: String?, expiresAt: Int, conn: Connection }
    let config: DaemonConfig
    private var server: Server?
    let lock = NSLock()
    private var states = [String: (SessionState, String?)]()
    private var subscribers = [String: Connection]()
    var pending = [String: Pending]()
    private let adapter = ClaudeCodeAdapter()
    let sink: SessionSink?
    let policy: ApprovalPolicy

    /// sink nil = memory-only. policy nil = FileAllowlistPolicy(config.allowlistPath) if set, else never allowlisted.
    public init(config: DaemonConfig, sink: SessionSink? = nil, policy: ApprovalPolicy? = nil) {
        self.config = config; self.sink = sink
        self.policy = policy ?? config.allowlistPath.map { FileAllowlistPolicy(path: $0) } ?? NeverAllowlisted()
    }

    public func start() throws {
        let s = Server(path: config.socketPath,
                       handler: { [self] m, c in handle(m, c) },
                       onClose: { [self] c in
                           lock.lock(); subscribers[c.id] = nil; lock.unlock()
                           connectionClosed(c)
                       })
        try s.start()
        server = s
    }
    public func stop() { server?.stop() }

    public func state(of session: String) -> SessionState? { lock.lock(); defer { lock.unlock() }; return states[session]?.0 }

    var subscriberList: [Connection] { lock.lock(); defer { lock.unlock() }; return Array(subscribers.values) }

    func handle(_ m: Message, _ conn: Connection) {
        switch m.type {
        case .subscribe:
            lock.lock(); subscribers[conn.id] = conn
            let snap = states; let pend = pending.values.sorted { $0.expiresAt < $1.expiresAt }; lock.unlock()
            for (sid, st) in snap { conn.send(Message(type: .stateChanged, sessionId: sid, state: st.0, reason: st.1)) }
            for p in pend { conn.send(pendingMessage(p)) }
        case .event:
            guard let sid = m.sessionId, let payload = m.payload else { return }
            log(["type": "event", "sessionId": sid, "payload": payload])
            if let ev = try? adapter.parse(event: Data(payload.utf8)) {
                let source = (try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])?["source"] as? String
                var title: String?
                if case .working = ev, let o = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
                   let p = o["prompt"] as? String { title = promptTitle(p) }
                apply(ev, sid, title: title, source: source)
            }
        case .approvalRequest: approvalRequest(m, conn)
        case .approve: userAnswer(m, conn, allow: true)
        case .deny: userAnswer(m, conn, allow: false)
        default: break
        }
    }

    private func persist(_ ev: AgentEvent, _ sid: String, title: String?, source: String? = nil) {
        guard let sink else { return }
        let now = Int(Date().timeIntervalSince1970)
        var kind: String, body: [String: String] = [:]
        switch ev {
        case .sessionStarted(let a):
            kind = "sessionStarted"
            if let a { sink.bindAgentSessionId(session: sid, a, allowReplace: ["clear", "resume"].contains(source ?? "")) }
        case .working: kind = "working"; if let title { sink.setTitleIfDefault(session: sid, title) }
        case .needsPermission(let t, let c, _): kind = "needsPermission"; body["tool"] = t; body["command"] = c
        case .needsInput(let r): kind = "needsInput"; body["reason"] = r.map { String($0.prefix(120)) }
        case .turnFinished: kind = "turnFinished"
        case .fileEdited(let p): kind = "fileEdited"; body["file"] = p
        case .sessionEnded(let e): kind = "sessionEnded"; body["reason"] = e ? "error" : "other"
        }
        let json = body.isEmpty ? nil : (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]))
            .flatMap { String(data: $0, encoding: .utf8) }
        sink.recordEvent(session: sid, kind: kind, payloadJSON: json, at: now)
        if let (st, reason) = resolvedState(ev, sid) { sink.setState(session: sid, state: st, reason: reason, at: now) }
    }

    /// `nextState`, except a session that had FINISHED its turn stays `done` when it ends cleanly (quitting Wheelhouse or closing Claude
    /// fires SessionEnd; that must not turn finished work into "idle").
    func resolvedState(_ ev: AgentEvent, _ sid: String) -> (SessionState, String?)? {
        guard let next = nextState(ev) else { return nil }
        if case .sessionEnded(false) = ev {
            lock.lock(); let known = states[sid]?.0; lock.unlock()
            if (known ?? sink?.storedState(session: sid)) == .done { return (.done, nil) }
        }
        return next
    }

    func apply(_ ev: AgentEvent, _ sid: String, title: String? = nil, source: String? = nil) {
        if let sink, !sink.knows(session: sid) { return } // unknown session: ignore, never create rows
        switch ev {   // the session moved on: any held approval is dead (Notification / file edits do not count)
        case .working, .turnFinished, .sessionEnded, .sessionStarted: supersede(session: sid)
        default: break
        }
        persist(ev, sid, title: title, source: source)
        guard let (st, reason) = resolvedState(ev, sid) else { return }
        lock.lock()
        let old = states[sid]; states[sid] = (st, reason)
        let subs = Array(subscribers.values); lock.unlock()
        if old?.0 != st || old?.1 != reason {
            log(["type": "stateChanged", "sessionId": sid, "state": st.rawValue, "reason": reason ?? ""])
            subs.forEach { $0.send(Message(type: .stateChanged, sessionId: sid, state: st, reason: reason)) }
        }
    }

    func log(_ fields: [String: String]) {
        guard let path = config.logPath else { return }
        var f = fields
        if ProcessInfo.processInfo.environment["WHEELHOUSE_LOG_FULL"] != "1" {   // N7: commands may hold secrets; log length + short hash only
            for k in ["command", "payload"] { if let v = f[k] { f[k] = nil; f[k + "Len"] = String(v.utf8.count); f[k + "Hash"] = shortHash(v) } }
            if let r = f["reason"], r.hasPrefix("Permission") { f["reason"] = "Permission · \(shortHash(r))" }
        }
        f["ts"] = ISO8601DateFormatter().string(from: Date())
        guard var data = try? JSONSerialization.data(withJSONObject: f, options: [.sortedKeys]) else { return }
        data.append(10)
        lock.lock(); defer { lock.unlock() }
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(data); try? h.close() }
    }
}

/// Stable 8-byte SHA-256 prefix (hex) for correlating log lines without revealing the text.
func shortHash(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() }
