import Testing
import Foundation
import WheelhouseIPC
import WheelhouseDaemon

final class FakeSink: SessionSink, @unchecked Sendable {
    let lock = NSLock()
    var log = [String](), title = "Session x"
    func knows(session: String) -> Bool { session == "s1" }
    private func add(_ s: String) { lock.lock(); log.append(s); lock.unlock() }
    func setState(session: String, state: SessionState, reason: String?, at: Int) { add("state \(state.rawValue) \(reason ?? "-")") }
    func recordEvent(session: String, kind: String, payloadJSON: String?, at: Int) { add("event \(kind) \(payloadJSON ?? "-")") }
    func setAgentSessionId(session: String, _ id: String) { add("agent \(id)") }
    func setTitleIfDefault(session: String, _ t: String) { add("title \(t)") }
}

@Suite(.serialized) struct SinkTests {
    @Test func persistsKnownIgnoresUnknown() throws {
        let sock = "/tmp/h-" + String(UUID().uuidString.prefix(8)) + ".sock"
        let sink = FakeSink()
        let d = Daemon(config: .init(socketPath: sock), sink: sink)
        daemonStartLock.lock(); try d.start(); daemonStartLock.unlock(); defer { d.stop(); try? FileManager.default.removeItem(atPath: sock) }
        let sub = try Client.connect(path: sock); sub.send(Message(type: .subscribe)); usleep(50_000)
        let c = try Client.connect(path: sock)
        func send(_ sid: String, _ obj: [String: Any]) {
            let p = (try? JSONSerialization.data(withJSONObject: obj)).map { String(decoding: $0, as: UTF8.self) }
            c.send(Message(type: .event, sessionId: sid, payload: p))
        }
        send("ghost", ["hook_event_name": "UserPromptSubmit", "prompt": "x"])
        send("s1", ["hook_event_name": "SessionStart", "session_id": "ag-1"])
        let first = next(sub) { $0.type == .stateChanged }
        #expect(first?.sessionId == "s1" && first?.state == .idle) // first event pushes though idle
        send("s1", ["hook_event_name": "UserPromptSubmit", "prompt": "  fix the\n  bug  " + String(repeating: "z", count: 80)])
        send("s1", ["hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": ["command": "ls"]])
        let w = next(sub) { $0.state == .waiting }
        #expect(w?.reason == "Permission · ls")
        usleep(100_000)
        sink.lock.lock(); defer { sink.lock.unlock() }
        #expect(sink.log.contains("agent ag-1"))
        #expect(sink.log.contains { $0.hasPrefix("title fix the bug zzz") && $0.count <= 66 })
        #expect(sink.log.contains(#"event needsPermission {"command":"ls","tool":"Bash"}"#))
        #expect(sink.log.contains("state waiting Permission · ls"))
        #expect(!sink.log.contains { $0.contains("ghost") } && d.state(of: "ghost") == nil)
    }
}
