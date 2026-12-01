import Foundation
import Darwin
import WheelhouseIPC
import WheelhouseDaemon

// Shared helpers for the M5 approval tests (docs/contracts/m5.md 7). Real unix sockets, no agent, no network.

struct ClosurePolicy: ApprovalPolicy {
    var f: @Sendable (String, String) throws -> Bool
    func isAllowlisted(tool: String, command: String) throws -> Bool { try f(tool, command) }
}
struct PolicyError: Error {}

/// Records everything the daemon persists. `known` = sessions that exist; `persist` = result of recordApproval.
final class RecSink: SessionSink, @unchecked Sendable {
    private let lock = NSLock()
    var known: Set<String>, persist: Bool
    private(set) var log = [String]()
    private(set) var resolved = [(id: String, decision: String)]()
    private(set) var recorded = [String]()
    init(known: Set<String> = ["s1", "s2"], persist: Bool = true) { self.known = known; self.persist = persist }
    private func add(_ s: String) { lock.lock(); log.append(s); lock.unlock() }
    func knows(session: String) -> Bool { known.contains(session) }
    func setState(session: String, state: SessionState, reason: String?, at: Int) { add("state \(session) \(state.rawValue)") }
    func recordEvent(session: String, kind: String, payloadJSON: String?, at: Int) { add("event \(session) \(kind)") }
    func setAgentSessionId(session: String, _ id: String) {}
    func setTitleIfDefault(session: String, _ title: String) {}
    func recordApproval(id: String, session: String, tool: String, command: String, cwd: String?, at: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if persist { recorded.append(id) }
        return persist
    }
    func resolveApproval(id: String, decision: String, at: Int) { lock.lock(); resolved.append((id, decision)); lock.unlock() }
    func expireUnresolvedApprovals(at: Int) {}
    var resolutions: [(id: String, decision: String)] { lock.lock(); defer { lock.unlock() }; return resolved }
    var allLog: [String] { lock.lock(); defer { lock.unlock() }; return log }
}

func waitUntil(_ secs: Double = 5, _ cond: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(secs)
    while Date() < end { if cond() { return true }; usleep(10_000) }
    return cond()
}

func payloadJSON(_ obj: [String: Any]) -> String {
    String(decoding: (try? JSONSerialization.data(withJSONObject: obj)) ?? Data(), as: UTF8.self)
}

/// An in-process daemon on a short socket path plus raw-socket "hooks" (no wheelhouse-hook process needed).
final class Rig: @unchecked Sendable {
    let env: Env
    var daemon: Daemon { env.daemon! }
    init(policy: ApprovalPolicy?, sink: SessionSink? = RecSink(), timeout: TimeInterval = 30) throws {
        env = try Env(startDaemon: false)
        env.daemon = Daemon(config: .init(socketPath: env.socket, logPath: env.log, allowlistPath: nil, approvalTimeout: timeout), sink: sink, policy: policy)
        daemonStartLock.lock(); defer { daemonStartLock.unlock() }
        try env.daemon?.start()
    }
    func subscribe() throws -> Connection { let c = try env.subscribe(); usleep(50_000); return c }
    /// A hook connection that has sent an approvalRequest for `cmd` (tool Bash by default).
    func request(_ cmd: String?, session: String = "s1", tool: String = "Bash", cwd: String = "/work/p") throws -> Connection {
        let c = try Client.connect(path: env.socket)
        var input: [String: Any] = [:]
        if let cmd { input["command"] = cmd }
        let p = hookPayload("PermissionRequest", ["tool_name": tool, "tool_input": input, "cwd": cwd])
        c.send(Message(type: .approvalRequest, sessionId: session, payload: payloadJSON(p)))
        return c
    }
    func event(_ name: String, session: String = "s1") throws {
        let c = try Client.connect(path: env.socket)
        c.send(Message(type: .event, sessionId: session, payload: payloadJSON(hookPayload(name))))
        usleep(60_000)
        c.close()
    }
}

extension Connection {
    func pending(timeout t: TimeInterval = 5) -> Message? { next(self, timeout: t) { $0.type == .approvalPending } }
    func resolved(timeout t: TimeInterval = 5, id: String? = nil) -> Message? {
        next(self, timeout: t) { $0.type == .approvalResolved && (id == nil || $0.approvalId == id) }
    }
    func decision(timeout t: TimeInterval = 5) -> Message? { next(self, timeout: t) { $0.type == .approvalDecision } }
}

/// A scripted unix-socket server (what a daemon looks like to wheelhouse-hook): accepts one client, reads the request line,
/// replies with `reply` (nil = never replies), then holds the connection open for `hold` seconds.
final class FakeServer: @unchecked Sendable {
    let path = "/tmp/fs-" + String(UUID().uuidString.prefix(8))
    private var fd: Int32 = -1
    init(reply: [UInt8]?, hold: TimeInterval = 5, closeImmediately: Bool = false) throws {
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
        let pb = Array(path.utf8CString)
        withUnsafeMutableBytes(of: &addr.sun_path) { b in pb.withUnsafeBytes { b.copyMemory(from: $0) } }
        let rc = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard rc == 0, listen(fd, 4) == 0 else { throw TestError() }
        let lfd = fd
        Thread.detachNewThread {
            let c = accept(lfd, nil, nil); if c < 0 { return }
            if closeImmediately { close(c); return }
            var b = [UInt8](repeating: 0, count: 65536), got = [UInt8]()
            while !got.contains(10) { let n = read(c, &b, b.count); if n <= 0 { break }; got += b[..<n] }
            if let reply { _ = reply.withUnsafeBytes { write(c, $0.baseAddress, reply.count) } }
            sleep(UInt32(hold)); close(c)
        }
    }
    deinit { close(fd); unlink(path) }
}
struct TestError: Error {}

/// A bare unix-socket client (no Connection framing) for malformed-input tests.
final class RawClient {
    let fd: Int32
    init(path: String) throws {
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
        let pb = Array(path.utf8CString)
        withUnsafeMutableBytes(of: &addr.sun_path) { b in pb.withUnsafeBytes { b.copyMemory(from: $0) } }
        var one: Int32 = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        let rc = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard rc == 0 else { close(fd); throw TestError() }
    }
    deinit { close(fd) }
    /// false once the peer has closed (EPIPE).
    @discardableResult func write(_ bytes: [UInt8]) -> Bool {
        return bytes.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count { let n = Darwin.write(fd, raw.baseAddress! + off, raw.count - off); if n < 0 { if errno == EINTR { continue }; return false }; off += n }
            return true
        }
    }
    /// Reads until a newline, EOF or timeout. nil on EOF/timeout with nothing read.
    func readLine(timeout: Double = 3) -> String? {
        var got = [UInt8](), b = [UInt8](repeating: 0, count: 4096)
        let end = Date().addingTimeInterval(timeout)
        while !got.contains(10) {
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let left = end.timeIntervalSinceNow
            if left <= 0 || poll(&p, 1, Int32(left * 1000)) <= 0 { break }
            let n = read(fd, &b, b.count); if n <= 0 { break }
            got += b[..<n]
        }
        return got.isEmpty ? nil : String(decoding: got, as: UTF8.self)
    }
    /// true if the server closed the connection within the timeout.
    func waitForEOF(timeout: Double = 5) -> Bool {
        var b = [UInt8](repeating: 0, count: 4096)
        let end = Date().addingTimeInterval(timeout)
        while end.timeIntervalSinceNow > 0 {
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&p, 1, 200) > 0 { if read(fd, &b, b.count) <= 0 { return true } }
        }
        return false
    }
}
