import Foundation
import WheelhouseIPC
import WheelhouseAgents

/// Approval flow (docs/contracts/m5.md 1.3). Resolution is ONE lock-guarded `pending.removeValue`: whoever removes it wins.
extension Daemon {
    private enum Cause {
        case approved, dismissed, timeout, hookGone, superseded, revoked
        var reason: String { "\(self)" }
        var allow: Bool { self == .approved }
        var dbDecision: String { self == .approved ? "allow" : self == .dismissed ? "deny" : "fallthrough" }
    }

    func pendingMessage(_ p: Pending) -> Message {
        Message(type: .approvalPending, sessionId: p.sessionId, tool: p.tool, command: p.command, cwd: p.cwd,
                approvalId: p.id, expiresAt: p.expiresAt)
    }

    /// Bounded (1 s) policy read; throwing, timing out or panicking all mean "not allowlisted" (I2).
    private func allowlisted(_ tool: String, _ command: String) -> Bool {
        final class Box: @unchecked Sendable { var v = false }
        let box = Box(), done = DispatchSemaphore(value: 0), policy = policy
        DispatchQueue.global().async { box.v = (try? policy.isAllowlisted(tool: tool, command: command)) ?? false; done.signal() }
        return done.wait(timeout: .now() + 1) == .success && box.v
    }

    func approvalRequest(_ m: Message, _ conn: Connection) {
        func fall(_ sid: String? = nil) { conn.send(Message(type: .approvalDecision, sessionId: sid, decision: .fallThrough)) }
        guard let sid = m.sessionId, sink?.knows(session: sid) ?? true else { return fall() }   // unknown session: never auto-approve
        var tool = m.tool, command = m.command, cwd = m.cwd
        if let p = m.payload, let ev = try? ClaudeCodeAdapter().parse(event: Data(p.utf8)),
           case .needsPermission(let t, let c, let w) = ev { tool = tool ?? t; command = command ?? c; cwd = cwd ?? w }
        let started = Date()   // the advertised expiry and the real hold both count from here
        log(["type": "approvalRequest", "sessionId": sid, "tool": tool ?? "", "command": command ?? ""])
        apply(.needsPermission(tool: tool ?? "unknown", command: command, cwd: cwd), sid)
        supersede(session: sid)   // a new request means the older hook is dead

        guard let tool, tool == "Bash", let command, allowlisted(tool, command) else { return fall(sid) }
        let id = UUID().uuidString, now = started.timeIntervalSince1970
        if let sink, !sink.recordApproval(id: id, session: sid, tool: tool, command: command, cwd: cwd, at: Int(now)) { return fall(sid) }
        let p = Pending(id: id, sessionId: sid, tool: tool, command: command, cwd: cwd,
                        expiresAt: Int(now + config.approvalTimeout), conn: conn)
        lock.lock(); pending[id] = p; lock.unlock()
        subscriberList.forEach { $0.send(pendingMessage(p)) }
        let hold = max(0, started.addingTimeInterval(config.approvalTimeout).timeIntervalSinceNow)
        DispatchQueue.global().asyncAfter(deadline: .now() + hold) { [self] in _ = finish(id, .timeout) }
    }

    /// UI approve/deny. approve must echo the exact command; anything else is answered `stale` to the sender only.
    func userAnswer(_ m: Message, _ conn: Connection, allow: Bool) {
        // The hook's own connection can never answer for itself (N3): treated as stale, pending untouched.
        let ok = m.approvalId.map { finish($0, allow ? .approved : .dismissed, echo: allow ? .some(m.command) : nil, notFrom: conn) } ?? false
        if !ok { conn.send(Message(type: .approvalResolved, approvalId: m.approvalId, decision: .fallThrough, reason: "stale")) }
    }

    func supersede(session: String) {
        lock.lock(); let ids = pending.values.filter { $0.sessionId == session }.map(\.id); lock.unlock()
        ids.forEach { _ = finish($0, .superseded) }
    }

    func connectionClosed(_ c: Connection) {
        lock.lock(); let ids = pending.values.filter { $0.conn === c }.map(\.id); lock.unlock()
        ids.forEach { _ = finish($0, .hookGone) }
    }

    /// echo: nil = no check; .some(x) = x must be byte-equal to the pending command (x nil = missing = mismatch).
    /// Returns false when nothing was resolved (unknown/already resolved/mismatch). The pending is untouched on mismatch.
    private func finish(_ id: String, _ cause: Cause, echo: String?? = nil, notFrom: Connection? = nil) -> Bool {
        lock.lock()
        guard let p = pending[id], p.conn !== notFrom, echo.map({ e in e.map { p.command.utf8.elementsEqual($0.utf8) } ?? false }) ?? true else {
            lock.unlock(); return false
        }
        pending[id] = nil
        lock.unlock()
        var cause = cause
        // N2: the rule may have been revoked while the sheet/bar was open; re-check right before allowing.
        if cause.allow, !allowlisted(p.tool, p.command) { cause = .revoked }
        let d: Decision = cause.allow ? .allow : .fallThrough
        if cause != .hookGone {
            let sent = p.conn.send(Message(type: .approvalDecision, sessionId: p.sessionId, approvalId: id, decision: d))
            if !sent && cause.allow { cause = .hookGone }   // N4: nobody received the allow
        }
        sink?.resolveApproval(id: id, decision: cause.dbDecision, at: Int(Date().timeIntervalSince1970))
        log(["type": "approvalResolved", "sessionId": p.sessionId, "approvalId": id, "decision": cause.allow ? "allow" : "fallthrough", "reason": cause.reason])
        subscriberList.forEach { $0.send(Message(type: .approvalResolved, sessionId: p.sessionId, approvalId: id, decision: cause.allow ? .allow : .fallThrough, reason: cause.reason)) }
        if cause.allow { apply(.working, p.sessionId) }
        return true
    }
}
