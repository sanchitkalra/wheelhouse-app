import Foundation
import WheelhouseCore

/// Finds which agent CLIs are installed. A GUI app has a minimal PATH, so ask the user's login shell, then fall back to common dirs.
public enum AgentInstalls {
    static let names: [(AgentID, String)] = [(.claude, "claude"), (.codex, "codex"), (.pi, "pi")]

    /// agent -> absolute path of its CLI. Runs off the caller's thread; never throws (nothing found = empty).
    public static func detect() async -> [AgentID: String] {
        await Task.detached(priority: .utility) { detectSync() }.value
    }

    static func detectSync(extraDirs: [String] = defaultDirs(), shell: String? = "/bin/zsh") -> [AgentID: String] {
        var found: [AgentID: String] = [:]
        if let shell, FileManager.default.isExecutableFile(atPath: shell) {
            let out = run(shell, ["-ilc", names.map { "command -v \($0.1)" }.joined(separator: "; ")], timeout: 4)
            for line in out.split(separator: "\n") where line.hasPrefix("/") {
                let path = String(line)
                if let (id, _) = names.first(where: { URL(fileURLWithPath: path).lastPathComponent == $0.1 }), FileManager.default.isExecutableFile(atPath: path) {
                    found[id] = found[id] ?? path
                }
            }
        }
        for (id, name) in names where found[id] == nil {
            if let p = extraDirs.map({ $0 + "/" + name }).first(where: { FileManager.default.isExecutableFile(atPath: $0) }) { found[id] = p }
        }
        return found
    }
    /// Instant lookup in the common install dirs (no shell). Used when a session starts before `detect()` has finished.
    public static func quickPath(_ name: String) -> String? {
        defaultDirs().map { $0 + "/" + name }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    static func defaultDirs() -> [String] {
        [NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.npm-global/bin", NSHomeDirectory() + "/.bun/bin"]
    }
    private static func run(_ exe: String, _ args: [String], timeout: TimeInterval) -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: exe); p.arguments = args; p.standardOutput = pipe; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice   // a chatty rc file must not stall on a full pipe
        guard (try? p.run()) != nil else { return "" }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); killer.cancel()
        return String(decoding: data, as: UTF8.self)
    }
}
