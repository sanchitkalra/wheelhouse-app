// fake-agent <script.jsonl> [--hook <path>]   (WHEELHOUSE_HOOK env also works; default: wheelhouse-hook next to this binary)
// Script lines: {"after_ms":200,"emit":"UserPromptSubmit"} {"emit":"PermissionRequest","tool":"Bash","command":"..."}
//               {"print":"text"} {"pwd":true} (prints PWD=<cwd>, marker file `cwd`) {"exit":1} {"hold":true}  (hold = stay alive until killed, like an idle interactive agent)
// WHEELHOUSE_FAKE_MARKER_DIR=<dir> (UI tests, m5.md 4.3): stdin goes raw if it is a tty, every byte received is appended to
//   <dir>/stdin.log, and when a PermissionRequest resolves a marker file `allowed` or `native` is written there.
import Foundation

/// Reads fd 0 on a thread: logs every byte (marker mode) and hands bytes to the native-prompt reader.
final class StdinPump: @unchecked Sendable {
    private let lock = NSLock(), sem = DispatchSemaphore(value: 0)
    private var buf = [UInt8](), eof = false
    init(logPath: String?) {
        if logPath != nil, isatty(0) != 0 { var t = termios(); tcgetattr(0, &t); cfmakeraw(&t); tcsetattr(0, TCSANOW, &t) }
        if let logPath { FileManager.default.createFile(atPath: logPath, contents: nil) }
        let log = logPath.flatMap { FileHandle(forWritingAtPath: $0) }
        Thread.detachNewThread { [self] in
            var chunk = [UInt8](repeating: 0, count: 4096)
            while true {
                let n = read(0, &chunk, chunk.count)
                if n <= 0 { break }
                if let log { log.seekToEndOfFile(); log.write(Data(chunk[..<n])) }   // every byte, unmodified
                lock.lock(); buf += chunk[..<n]; lock.unlock(); sem.signal()
            }
            lock.lock(); eof = true; lock.unlock(); sem.signal()
        }
    }
    /// Blocks until a line terminator (\n or \r) or EOF; nil on EOF with nothing read.
    func readLine() -> String? {
        var line = [UInt8]()
        while true {
            lock.lock()
            if let i = buf.firstIndex(where: { $0 == 10 || $0 == 13 }) {
                line = Array(buf[..<i]); buf.removeFirst(i + 1); lock.unlock(); return String(decoding: line, as: UTF8.self)
            }
            let done = eof; lock.unlock()
            if done { lock.lock(); let rest = buf; buf = []; lock.unlock(); return rest.isEmpty ? nil : String(decoding: rest, as: UTF8.self) }
            sem.wait()
        }
    }
}

let args = Array(CommandLine.arguments.dropFirst())
guard let scriptPath = args.first, let text = try? String(contentsOfFile: scriptPath, encoding: .utf8) else {
    FileHandle.standardError.write(Data("usage: fake-agent <script.jsonl> [--hook path]\n".utf8)); exit(2)
}
let selfDir = (Bundle.main.executablePath ?? CommandLine.arguments[0] as String) as NSString // argv[0] is "-fake-agent" under login(1)
let selfDirPath = selfDir.deletingLastPathComponent
let hook = args.firstIndex(of: "--hook").map { args[$0 + 1] } ?? ProcessInfo.processInfo.environment["WHEELHOUSE_HOOK"]
    ?? (selfDirPath.isEmpty ? "." : selfDirPath) + "/wheelhouse-hook"
let agentSession = UUID().uuidString
let cwd = FileManager.default.currentDirectoryPath
let markerDir = ProcessInfo.processInfo.environment["WHEELHOUSE_FAKE_MARKER_DIR"].flatMap { $0.isEmpty ? nil : $0 }
let pump = StdinPump(logPath: markerDir.map { $0 + "/stdin.log" })
func marker(_ name: String, _ detail: String) {
    guard let markerDir else { return }
    try? detail.write(toFile: markerDir + "/" + name, atomically: true, encoding: .utf8)
}

/// Runs wheelhouse-hook with realistic stdin JSON; returns its stdout.
func emit(_ event: String, _ extra: [String: Any] = [:]) -> String {
    var obj: [String: Any] = ["session_id": agentSession, "transcript_path": "/tmp/fake-agent.jsonl",
                              "cwd": cwd, "hook_event_name": event]
    obj.merge(extra) { $1 }
    let p = Process(), inp = Pipe(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: hook); p.standardInput = inp; p.standardOutput = out
    do { try p.run() } catch { print("[fake-agent] cannot run \(hook)"); return "" }
    inp.fileHandleForWriting.write((try? JSONSerialization.data(withJSONObject: obj)) ?? Data())
    try? inp.fileHandleForWriting.close()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

for raw in text.split(separator: "\n") where !raw.trimmingCharacters(in: .whitespaces).isEmpty {
    guard let step = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else { continue }
    if let ms = step["after_ms"] as? Int { usleep(UInt32(ms) * 1000) }
    if let s = step["print"] as? String { print(s) }
    if step["pwd"] as? Bool == true { print("PWD=\(cwd)"); fflush(stdout); marker("cwd", cwd) }   // M-T: tests assert where the session runs
    if step["hold"] as? Bool == true { while true { sleep(3600) } }
    if let code = step["exit"] as? Int {
        _ = emit("SessionEnd", ["reason": code == 0 ? "other" : "error"])
        exit(Int32(code))
    }
    guard let name = step["emit"] as? String else { continue }
    switch name {
    case "PermissionRequest":
        let tool = step["tool"] as? String ?? "Bash", cmd = step["command"] as? String ?? ""
        let out = emit(name, ["tool_name": tool, "tool_input": ["command": cmd]])
        if out.contains("\"behavior\":\"allow\"") {
            marker("allowed", cmd)
            print("[fake-agent] approved by Wheelhouse: \(cmd)")
        } else {
            marker("native", cmd)
            print("[fake-agent] Allow \(tool) `\(cmd)`? [y/N] ", terminator: "")
            fflush(stdout)
            print(pump.readLine() ?? "(no input)")
        }
    case "Notification": _ = emit(name, ["message": step["message"] as? String ?? "Claude needs your input", "notification_type": "permission_prompt"])
    case "Stop": _ = emit(name, ["last_assistant_message": "Done."])
    case "SessionStart": _ = emit(name, ["source": "startup"])
    case "PostToolUse": _ = emit(name, ["tool_name": "Edit", "tool_input": ["file_path": step["path"] as? String ?? cwd + "/file.txt"]])
    default: _ = emit(name)
    }
}
