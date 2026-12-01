import Foundation
import WheelhouseCore
import WheelhouseDaemon
import WheelhouseIPC

/// WheelhouseStore-backed persistence for wheelhoused. Errors are logged to stderr, never fatal.
struct StoreSink: SessionSink {
    let store: WheelhouseStore

    private func run(_ what: String, _ f: () throws -> Void) {
        do { try f() } catch { FileHandle.standardError.write(Data("wheelhoused: \(what): \(error)\n".utf8)) }
    }
    func knows(session: String) -> Bool { ((try? store.session(id: session)) ?? nil) != nil }
    func setState(session: String, state: WheelhouseIPC.SessionState, reason: String?, at: Int) {
        guard let s = WheelhouseCore.SessionState(rawValue: state.rawValue) else { return }
        run("setState") { try store.setSessionState(id: session, state: s, reason: reason, at: at) }
    }
    func recordEvent(session: String, kind: String, payloadJSON: String?, at: Int) {
        run("recordEvent") { try store.recordEvent(sessionId: session, kind: kind, payloadJSON: payloadJSON, at: at) }
    }
    func setAgentSessionId(session: String, _ id: String) {
        run("setAgentSessionId") { try store.setAgentSessionId(id: session, id) }
    }
    func storedState(session: String) -> WheelhouseIPC.SessionState? {
        ((try? store.session(id: session)) ?? nil).flatMap { WheelhouseIPC.SessionState(rawValue: $0.state.rawValue) }
    }
    func bindAgentSessionId(session: String, _ id: String, allowReplace: Bool) {
        let cur = ((try? store.session(id: session)) ?? nil)?.agentSessionId
        if cur == nil || cur?.isEmpty == true || allowReplace { setAgentSessionId(session: session, id) }   // first id binds; a 2nd `startup` is another process
    }
    func setTitleIfDefault(session: String, _ title: String) {
        guard let cur = (try? store.session(id: session)) ?? nil,
              cur.title.hasPrefix("Claude Code") || cur.title.hasPrefix("Session ") else { return }
        run("setTitle") { try store.setSessionTitle(id: session, title) }
    }
    func recordApproval(id: String, session: String, tool: String, command: String, cwd: String?, at: Int) -> Bool {
        do { try store.insertPendingApproval(id: id, sessionId: session, tool: tool, command: command, cwd: cwd, at: at); return true }
        catch { FileHandle.standardError.write(Data("wheelhoused: recordApproval: \(error)\n".utf8)); return false }
    }
    func resolveApproval(id: String, decision: String, at: Int) {
        guard let d = ApprovalDecisionRecord(rawValue: decision) else { return }
        run("resolveApproval") { try store.resolvePendingApproval(id: id, decision: d, at: at) }
    }
    func expireUnresolvedApprovals(at: Int) { run("expireUnresolvedApprovals") { _ = try store.expireUnresolvedApprovals(at: at) } }
}
