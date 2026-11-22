import Foundation
import HelmIPC
import HelmDaemon
import HelmCore

// helmd            run the daemon (env: HELM_SOCKET, HELM_DB (persist to the app's SQLite; unset = memory only), HELM_LOG, HELM_ALLOWLIST, HELM_APPROVAL_TIMEOUT)
// helmd --watch    print state changes and pending approvals
// helmd --approve <id>
let args = CommandLine.arguments.dropFirst()
setvbuf(stdout, nil, _IOLBF, 0)

func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }

switch args.first {
case "--watch":
    guard let c = try? Client.connect() else { fail("helmd: cannot connect to \(IPC.socketPath())") }
    c.send(Message(type: .subscribe))
    while let m = c.receive() {
        switch m.type {
        case .stateChanged: print("state \(m.sessionId ?? "?") \(m.state?.rawValue ?? "?") \(m.reason ?? "")")
        case .approvalPending: print("pending \(m.approvalId ?? "?") \(m.sessionId ?? "?") \(m.command ?? "")")
        case .approvalResolved: print("resolved \(m.approvalId ?? "?") \(m.decision?.rawValue ?? "?")")
        default: break
        }
    }
case "--approve":
    guard args.count == 2, let id = args.dropFirst().first else { fail("usage: helmd --approve <id>") }
    guard let c = try? Client.connect() else { fail("helmd: cannot connect to \(IPC.socketPath())") }
    c.send(Message(type: .approve, approvalId: id))
    c.close() // ponytail: no ack; --watch shows `resolved`
case nil:
    var sink: StoreSink?
    if let db = ProcessInfo.processInfo.environment["HELM_DB"], !db.isEmpty {
        do { sink = StoreSink(store: try HelmStore(path: db)) } catch { fail("helmd: cannot open HELM_DB: \(error)") }
    }
    let d = Daemon(config: .fromEnv(), sink: sink)
    do { try d.start() } catch { fail("helmd: \(error)") }
    signal(SIGTERM, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    src.setEventHandler { d.stop(); exit(0) }
    src.resume()
    if let pp = ProcessInfo.processInfo.environment["HELM_PARENT_PID"].flatMap({ pid_t($0) }) { // exit when Helm.app dies (crash/SIGKILL) so no orphan keeps the socket
        let t = DispatchSource.makeTimerSource(queue: .main)   // not Timer: dispatchMain() never runs the run loop
        t.schedule(deadline: .now() + 2, repeating: 2)
        t.setEventHandler { if kill(pp, 0) != 0 && errno == ESRCH { d.stop(); exit(0) } }
        t.resume()
    }
    dispatchMain()
default:
    fail("usage: helmd [--watch | --approve <id>]")
}
