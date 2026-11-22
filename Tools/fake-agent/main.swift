// fake-agent <script.jsonl> [--hook <path>]   (HELM_HOOK env also works; default: helm-hook next to this binary)
// Script lines: {"after_ms":200,"emit":"UserPromptSubmit"} {"emit":"PermissionRequest","tool":"Bash","command":"..."}
//               {"print":"text"} {"exit":1}
import Foundation

let args = Array(CommandLine.arguments.dropFirst())
guard let scriptPath = args.first, let text = try? String(contentsOfFile: scriptPath, encoding: .utf8) else {
    FileHandle.standardError.write(Data("usage: fake-agent <script.jsonl> [--hook path]\n".utf8)); exit(2)
}
let selfDir = (Bundle.main.executablePath ?? CommandLine.arguments[0] as String) as NSString // argv[0] is "-fake-agent" under login(1)
let selfDirPath = selfDir.deletingLastPathComponent
let hook = args.firstIndex(of: "--hook").map { args[$0 + 1] } ?? ProcessInfo.processInfo.environment["HELM_HOOK"]
    ?? (selfDirPath.isEmpty ? "." : selfDirPath) + "/helm-hook"
let agentSession = UUID().uuidString
let cwd = FileManager.default.currentDirectoryPath

/// Runs helm-hook with realistic stdin JSON; returns its stdout.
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
            print("[fake-agent] approved by Helm: \(cmd)")
        } else {
            print("[fake-agent] Allow \(tool) `\(cmd)`? [y/N] ", terminator: "")
            fflush(stdout)
            print(readLine() ?? "(no input)")
        }
    case "Notification": _ = emit(name, ["message": step["message"] as? String ?? "Claude needs your input", "notification_type": "permission_prompt"])
    case "Stop": _ = emit(name, ["last_assistant_message": "Done."])
    case "SessionStart": _ = emit(name, ["source": "startup"])
    case "PostToolUse": _ = emit(name, ["tool_name": "Edit", "tool_input": ["file_path": step["path"] as? String ?? cwd + "/file.txt"]])
    default: _ = emit(name)
    }
}
