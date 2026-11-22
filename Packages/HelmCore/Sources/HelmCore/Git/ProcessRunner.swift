import Foundation

struct ProcessResult: Sendable { var status: Int32; var stdout: String; var stderr: String; var timedOut = false; var launchFailed = false }

/// Runs an executable with an argument array (never a shell), off the calling thread, with a timeout.
enum ProcessRunner {
    static func run(_ exe: String, _ args: [String], cwd: String? = nil, env: [String: String] = [:], timeout: TimeInterval) async -> ProcessResult {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async { cont.resume(returning: runSync(exe, args, cwd: cwd, env: env, timeout: timeout)) }
        }
    }

    private static func runSync(_ exe: String, _ args: [String], cwd: String?, env: [String: String], timeout: TimeInterval) -> ProcessResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        p.environment = ProcessInfo.processInfo.environment.merging(env) { _, new in new }
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return ProcessResult(status: -1, stdout: "", stderr: "\(error)", launchFailed: true) }

        let timedOut = LockedFlag()
        let killer = DispatchWorkItem {
            guard p.isRunning else { return }   // exited just as the timer fired: not a timeout
            timedOut.set(); p.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let errBox = LockedData()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { errBox.set(err.fileHandleForReading.readDataToEndOfFile()); group.leave() }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        p.waitUntilExit()
        killer.cancel()
        return ProcessResult(status: p.terminationStatus, stdout: String(decoding: outData, as: UTF8.self),
                             stderr: String(decoding: errBox.get(), as: UTF8.self), timedOut: timedOut.get())
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let l = NSLock(); private var v = false
    func set() { l.lock(); v = true; l.unlock() }
    func get() -> Bool { l.lock(); defer { l.unlock() }; return v }
}
private final class LockedData: @unchecked Sendable {
    private let l = NSLock(); private var v = Data()
    func set(_ d: Data) { l.lock(); v = d; l.unlock() }
    func get() -> Data { l.lock(); defer { l.unlock() }; return v }
}
