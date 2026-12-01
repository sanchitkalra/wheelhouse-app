import Foundation
import WheelhouseIPC
import WheelhouseDaemon
import WheelhouseCore

// wheelhoused            run the daemon (env: WHEELHOUSE_SOCKET, WHEELHOUSE_DB (persist to the app's SQLite; unset = memory only), WHEELHOUSE_LOG, WHEELHOUSE_ALLOWLIST (only without WHEELHOUSE_DB), WHEELHOUSE_APPROVAL_TIMEOUT (the hook's wait; wheelhoused holds 2 s less))
// wheelhoused --watch    print state changes and pending approvals
// wheelhoused --approve <id>
let args = CommandLine.arguments.dropFirst()
setvbuf(stdout, nil, _IOLBF, 0)

/// Waits up to 3 s for the reply to our approve (a `stale` resolved, or the matching resolution).
func next(_ c: Connection, _ id: String) -> Message? {
    while let m = c.receive(timeout: 3) { if m.type == .approvalResolved, m.approvalId == id { return m } }
    return nil
}
func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }

switch args.first {
case "--watch":
    guard let c = try? Client.connect() else { fail("wheelhoused: cannot connect to \(IPC.socketPath())") }
    c.send(Message(type: .subscribe))
    while let m = c.receive() {
        switch m.type {
        case .stateChanged: print("state \(m.sessionId ?? "?") \(m.state?.rawValue ?? "?") \(m.reason ?? "")")
        case .approvalPending: print("pending \(m.approvalId ?? "?") \(m.sessionId ?? "?") \(m.command ?? "")")
        case .approvalResolved: print("resolved \(m.approvalId ?? "?") \(m.decision?.rawValue ?? "?") \(m.reason ?? "")")
        default: break
        }
    }
case "--approve":
    guard args.count == 2, let id = args.dropFirst().first else { fail("usage: wheelhoused --approve <id>") }
    guard let c = try? Client.connect() else { fail("wheelhoused: cannot connect to \(IPC.socketPath())") }
    c.send(Message(type: .subscribe))   // learn the exact command from the snapshot, then echo it
    while let m = c.receive(timeout: 3) {
        if m.type == .approvalPending, m.approvalId == id, let cmd = m.command {
            c.send(Message(type: .approve, command: cmd, approvalId: id))
            if let r = next(c, id), r.reason == "stale" { fail("wheelhoused: approval \(id) is stale") }
            c.close(); exit(0)
        }
    }
    fail("wheelhoused: no pending approval \(id)")
case nil:
    var sink: StoreSink?, policy: ApprovalPolicy?
    if let db = ProcessInfo.processInfo.environment["WHEELHOUSE_DB"], !db.isEmpty {
        do {
            let store = try WheelhouseStore(path: db)
            sink = StoreSink(store: store); policy = StoreRuleSource(store: store)
            try store.expireUnresolvedApprovals(at: Int(Date().timeIntervalSince1970))   // I6: never replayed
            DispatchQueue.global(qos: .utility).async {   // N7: 30-day retention, off the hot path
                _ = try? store.pruneResolvedApprovals(before: Int(Date().timeIntervalSince1970) - 30 * 86_400)
            }
        } catch { fail("wheelhoused: cannot open WHEELHOUSE_DB: \(error)") }
    }
    let d = Daemon(config: .fromEnv(), sink: sink, policy: policy)
    do { try d.start() } catch { fail("wheelhoused: \(error)") }
    signal(SIGTERM, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    src.setEventHandler { d.stop(); exit(0) }
    src.resume()
    if let pp = ProcessInfo.processInfo.environment["WHEELHOUSE_PARENT_PID"].flatMap({ pid_t($0) }) { // exit when Wheelhouse.app dies (crash/SIGKILL) so no orphan keeps the socket
        let t = DispatchSource.makeTimerSource(queue: .main)   // not Timer: dispatchMain() never runs the run loop
        t.schedule(deadline: .now() + 2, repeating: 2)
        t.setEventHandler { if kill(pp, 0) != 0 && errno == ESRCH { d.stop(); exit(0) } }
        t.resume()
    }
    dispatchMain()
default:
    fail("usage: wheelhoused [--watch | --approve <id>]")
}
