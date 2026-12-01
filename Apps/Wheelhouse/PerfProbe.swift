#if DEBUG
import Foundation

/// DEBUG only: appends `{"event":"commandBar.open","ms":<float>}` lines to $WHEELHOUSE_PERF_FILE (open latency: entry of
/// `ShellModel.openCommandBar()` to the panel's first drawn frame). No-op without the variable.
@MainActor
enum PerfProbe {
    private static var started: ContinuousClock.Instant?
    private static let path = ProcessInfo.processInfo.environment["WHEELHOUSE_PERF_FILE"].flatMap { $0.isEmpty ? nil : $0 }

    static func beginOpen() { if path != nil { started = .now } }

    static func endOpen() {
        guard let path, let started else { return }
        self.started = nil
        let d = ContinuousClock.now - started
        let ms = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
        let line = Data("{\"event\":\"commandBar.open\",\"ms\":\(String(format: "%.3f", ms))}\n".utf8)
        if let h = FileHandle(forWritingAtPath: path) { defer { try? h.close() }; _ = try? h.seekToEnd(); try? h.write(contentsOf: line) }
        else { FileManager.default.createFile(atPath: path, contents: line) }
    }
}
#endif
