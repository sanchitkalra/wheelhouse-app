import Foundation
import WheelhouseIPC
import WheelhouseDaemon

let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// Compiles a single-file tool once per test run (wheelhouse-hook / fake-agent are single main.swift files).
enum Tools {
    static let dir: URL = {
        let d = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ht-bin-\(getpid())")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    static func build(_ src: String, _ name: String) -> String {
        let out = dir.appendingPathComponent(name).path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        p.arguments = ["swiftc", "-O", repoRoot.appendingPathComponent(src).path, "-o", out]
        p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
        return out
    }
    static let hook = build("Apps/wheelhouse-hook/main.swift", "wheelhouse-hook")
    static let fakeAgent = build("Tools/fake-agent/main.swift", "fake-agent")
}

/// Server.start does `let old = umask(0o177) ... umask(old)`: two servers starting at once in one process can leave the process umask at 0o177
/// (new directories lose their x bit, EACCES everywhere). wheelhoused starts one server, but the tests start many in parallel, so starts are serialised here.
let daemonStartLock = NSLock()

final class Env: @unchecked Sendable {
    let dir: String, socket: String, log: String, allowlist: String
    var daemon: Daemon?
    init(allowlist lines: [String] = [], timeout: TimeInterval = 30, startDaemon: Bool = true) throws {
        daemonStartLock.lock(); defer { daemonStartLock.unlock() }
        dir = "/tmp/h-" + String(UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        socket = dir + "/s"; log = dir + "/log.jsonl"; allowlist = dir + "/allow"
        try lines.joined(separator: "\n").write(toFile: allowlist, atomically: true, encoding: .utf8)
        if startDaemon {
            daemon = Daemon(config: .init(socketPath: socket, logPath: log, allowlistPath: allowlist, approvalTimeout: timeout))
            try daemon?.start()
        }
    }
    deinit { daemon?.stop(); try? FileManager.default.removeItem(atPath: dir) }

    func subscribe() throws -> Connection {
        let c = try Client.connect(path: socket)
        c.send(Message(type: .subscribe))
        return c
    }

    struct Result { var stdout: String; var status: Int32; var seconds: Double }

    func hook(_ payload: [String: Any], session: String? = "s1", timeout: String? = nil) -> Result {
        let json = String(decoding: (try? JSONSerialization.data(withJSONObject: payload)) ?? Data(), as: UTF8.self)
        return runHook(stdin: json, session: session, timeout: timeout)
    }
    func runHook(stdin: String, session: String?, timeout: String?) -> Result {
        let p = Process(), i = Pipe(), o = Pipe()
        p.executableURL = URL(fileURLWithPath: Tools.hook); p.standardInput = i; p.standardOutput = o
        var e = ["WHEELHOUSE_SOCKET": socket, "HOME": dir]
        if let session { e["WHEELHOUSE_SESSION_ID"] = session }
        if let timeout { e["WHEELHOUSE_APPROVAL_TIMEOUT"] = timeout }
        p.environment = e
        let t0 = Date()
        try? p.run()
        i.fileHandleForWriting.write(Data(stdin.utf8)); try? i.fileHandleForWriting.close()
        let out = o.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return Result(stdout: String(decoding: out, as: UTF8.self), status: p.terminationStatus, seconds: Date().timeIntervalSince(t0))
    }
}

func hookPayload(_ name: String, _ extra: [String: Any] = [:]) -> [String: Any] {
    ["session_id": "agent-1", "transcript_path": "/tmp/t", "cwd": "/work/p", "hook_event_name": name].merging(extra) { $1 }
}
func permission(_ cmd: String) -> [String: Any] {
    hookPayload("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": cmd]])
}

/// Reads until a message satisfying `where` arrives (nil on timeout).
func next(_ c: Connection, timeout: TimeInterval = 5, where f: (Message) -> Bool) -> Message? {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end { guard let m = c.receive(timeout: end.timeIntervalSinceNow) else { return nil }; if f(m) { return m } }
    return nil
}

let allowJSON = #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#
