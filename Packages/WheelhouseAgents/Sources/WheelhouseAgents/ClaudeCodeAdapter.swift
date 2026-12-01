import Foundation
import WheelhouseCore

public enum AgentParseError: Error, Equatable { case malformedJSON, missingEventName }

/// Maps Claude Code hook stdin JSON to AgentEvent (WHEELHOUSE_PLAN.md §6.2).
public struct ClaudeCodeAdapter: AgentAdapter {
    public let id = AgentID.claude
    public let displayName = "Claude Code"
    private let environment: [String: String]
    public init(environment: [String: String] = ProcessInfo.processInfo.environment) { self.environment = environment }

    private var extraArgs: [String] {
        (environment["WHEELHOUSE_CLAUDE_EXTRA_ARGS"] ?? "").split(separator: " ").map(String.init)
    }
    public func launchCommand(for s: Session, wheelhouseEnv: [String: String]) -> LaunchSpec { launchCommand(for: s, wheelhouseEnv: wheelhouseEnv, mode: .normal) }
    public var supportsBypass: Bool { true }
    /// Bypass = `--dangerously-skip-permissions`. Not remembered on resume: a resumed session starts with normal prompts.
    public func launchCommand(for s: Session, wheelhouseEnv: [String: String], mode: LaunchMode) -> LaunchSpec {
        launchCommand(for: s, wheelhouseEnv: wheelhouseEnv, mode: mode, prompt: nil)
    }
    /// The prompt is a trailing argv element (`claude "<prompt>"`; `--` first if it starts with a dash). commandLine quotes it.
    public func launchCommand(for s: Session, wheelhouseEnv: [String: String], mode: LaunchMode, prompt: String?) -> LaunchSpec {
        let t = prompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let tail = t.isEmpty ? [] : (t.hasPrefix("-") ? ["--", t] : [t])
        return LaunchSpec(argv: ["claude"] + (mode == .bypassPermissions ? ["--dangerously-skip-permissions"] : []) + extraArgs + tail,
                          env: wheelhouseEnv, cwd: s.cwd)
    }
    public func resumeCommand(for s: Session, wheelhouseEnv: [String: String]) -> LaunchSpec? {
        guard let a = s.agentSessionId, !a.isEmpty else { return nil }
        return LaunchSpec(argv: ["claude", "--resume", a] + extraArgs, env: wheelhouseEnv, cwd: s.cwd)
    }
    /// `~/.claude/projects/<cwd, non-alphanumerics → "-">/<session id>.jsonl`
    func transcriptURL(_ s: Session) -> URL? {
        guard let a = s.agentSessionId, !a.isEmpty else { return nil }
        let dir = String(s.cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        let home = environment["WHEELHOUSE_CLAUDE_HOME"] ?? NSHomeDirectory() + "/.claude"
        return URL(fileURLWithPath: home).appendingPathComponent("projects/\(dir)/\(a).jsonl")
    }
    public func canResume(_ s: Session) -> Bool { transcriptURL(s).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
    /// Last `/rename` title, else Claude's generated one. Cheap enough to poll: cached per file until its size or mtime changes,
    /// and the search runs on the mapped file from the end. Safe to call off the main thread.
    public func sessionTitle(for s: Session) -> String? {
        guard let u = transcriptURL(s) else { return nil }
        return TitleCache.shared.title(for: u) { d in
            Self.lastValue(of: "customTitle", in: d) ?? Self.lastValue(of: "aiTitle", in: d)
        }
    }
    /// The last `"key":"…"` string value in the transcript (key order within the entry does not matter).
    static func lastValue(of key: String, in d: Data) -> String? {
        guard let r = d.range(of: Data("\"\(key)\":\"".utf8), options: .backwards) else { return nil }
        var i = r.upperBound, esc = false
        while i < d.endIndex, i - r.upperBound < 2000 {
            let c = d[i]
            if esc { esc = false } else if c == UInt8(ascii: "\\") { esc = true } else if c == UInt8(ascii: "\"") {
                let raw = Data("\"".utf8) + d[r.upperBound..<i] + Data("\"".utf8)
                return (try? JSONDecoder().decode(String.self, from: raw)).flatMap { $0.isEmpty ? nil : $0 }
            }
            i += 1
        }
        return nil
    }
    public func hookSnippet(wheelhouseHookPath: String) -> String {
        func entry(_ name: String, timeout: Int? = nil) -> String {
            let t = timeout.map { ", \"timeout\": \($0)" } ?? ""
            return "    \"\(name)\": [{ \"hooks\": [{ \"type\": \"command\", \"command\": \(json(wheelhouseHookPath))\(t) }] }]"
        }
        let names = ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Notification", "Stop", "SessionEnd"]
        return "{\n  \"hooks\": {\n" + names.map { entry($0, timeout: $0 == "PermissionRequest" ? 40 : nil) }.joined(separator: ",\n") + "\n  }\n}\n"
    }
    private func json(_ s: String) -> String {
        (try? JSONSerialization.data(withJSONObject: [s], options: [.withoutEscapingSlashes]))
            .flatMap { String(data: $0, encoding: .utf8) }.map { String($0.dropFirst().dropLast()) } ?? "\"\""
    }

    /// nil = known-irrelevant or unknown event (fail soft). Throws only on unparseable input.
    public func parse(event: Data) throws -> AgentEvent? {
        guard let obj = try? JSONSerialization.jsonObject(with: event) as? [String: Any] else {
            throw AgentParseError.malformedJSON
        }
        guard let name = obj["hook_event_name"] as? String else { throw AgentParseError.missingEventName }
        let input = obj["tool_input"] as? [String: Any]
        switch name {
        case "SessionStart": return .sessionStarted(agentSessionID: obj["session_id"] as? String)
        case "UserPromptSubmit": return .working
        case "PermissionRequest":
            return .needsPermission(tool: obj["tool_name"] as? String ?? "unknown",
                                    command: input?["command"] as? String,
                                    cwd: obj["cwd"] as? String)
        case "Notification":
            let message = obj["message"] as? String
            switch obj["notification_type"] as? String {
            case "permission_prompt", "elicitation_dialog": return .needsInput(reason: message)
            case "idle_prompt": return nil // ~60s after a finished turn: nothing is blocked on the user
            case nil: return message == nil ? nil : .needsInput(reason: message) // older payloads
            default: return nil // e.g. auth_success
            }
        case "Stop": return .turnFinished
        case "PostToolUse":
            guard let path = input?["file_path"] as? String else { return nil }
            return .fileEdited(path: path)
        // ponytail: "error" is a guess; real failures likely come from the PTY exit code (open question).
        case "SessionEnd": return .sessionEnded(error: (obj["reason"] as? String) == "error")
        default: return nil
        }
    }
}

/// Per-transcript memo keyed by (size, mtime): an unchanged file is never re-scanned.
private final class TitleCache: @unchecked Sendable {
    static let shared = TitleCache()
    private let lock = NSLock()
    private var memo: [String: (size: Int, mtime: Date, title: String?)] = [:]
    func title(for url: URL, scan: (Data) -> String?) -> String? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (a[.size] as? NSNumber)?.intValue, let mtime = a[.modificationDate] as? Date else { return nil }
        lock.lock(); let hit = memo[url.path]; lock.unlock()
        if let hit, hit.size == size, hit.mtime == mtime { return hit.title }
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let t = scan(d)
        lock.lock(); memo[url.path] = (size, mtime, t); lock.unlock()
        return t
    }
}
