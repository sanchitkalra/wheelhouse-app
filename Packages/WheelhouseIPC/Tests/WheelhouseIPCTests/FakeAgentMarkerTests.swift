import Foundation
import Testing
import WheelhouseIPC
import WheelhouseDaemon

// Tools/fake-agent marker + stdin.log behaviour (docs/contracts/m5.md 4.3). Used by the XCUITests, verified here without a GUI.

private let gradle = #"./gradlew :payments:test --tests "*BioKycCallback*""#
private let scripts = repoRoot.appendingPathComponent("Tools/fake-agent/scripts")

private func launch(_ script: String, rig: Rig, markers: String) throws -> (Process, Pipe) {
    let p = Process(), i = Pipe()
    p.executableURL = URL(fileURLWithPath: Tools.fakeAgent)
    p.arguments = [scripts.appendingPathComponent(script).path, "--hook", Tools.hook]
    p.environment = ["WHEELHOUSE_SOCKET": rig.env.socket, "WHEELHOUSE_SESSION_ID": "s1", "HOME": rig.env.dir, "WHEELHOUSE_FAKE_MARKER_DIR": markers]
    p.standardInput = i; p.standardOutput = FileHandle.nullDevice
    try p.run()
    return (p, i)
}
private func markerDir() throws -> String {
    let d = "/tmp/fm-" + String(UUID().uuidString.prefix(8))
    try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
    return d
}
private func read(_ p: String) -> String? { try? String(contentsOfFile: p, encoding: .utf8) }

@Suite(.serialized) struct FakeAgentMarkerTests {
    @Test func scriptsExist() {
        for n in ["permission-allowlisted-hold.jsonl", "permission-fallthrough.jsonl", "permission-allowlisted.jsonl"] {
            #expect(FileManager.default.fileExists(atPath: scripts.appendingPathComponent(n).path), "\(n)")
        }
        let text = (try? String(contentsOf: scripts.appendingPathComponent("permission-allowlisted-hold.jsonl"), encoding: .utf8)) ?? ""
        #expect(text.contains("BioKycCallback") && text.contains("PermissionRequest"), "uses the seeded allowlisted command")
    }

    @Test func allowedMarkerAndStayAliveAfterScript() throws {
        let rig = try Rig(policy: ClosurePolicy { _, c in c == gradle })
        let sub = try rig.subscribe()
        let dir = try markerDir(); defer { try? FileManager.default.removeItem(atPath: dir) }
        let (p, stdin) = try launch("permission-allowlisted-hold.jsonl", rig: rig, markers: dir)
        defer { p.terminate() }
        let pending = try #require(sub.pending())
        #expect(read(dir + "/allowed") == nil && read(dir + "/native") == nil, "no marker while the permission is unresolved")
        sub.send(Message(type: .approve, command: pending.command, approvalId: pending.approvalId))
        #expect(waitUntil { read(dir + "/allowed") != nil })
        #expect(read(dir + "/allowed") == gradle)
        #expect(read(dir + "/native") == nil)
        #expect(next(sub) { $0.state == .done } != nil, "script continued to Stop")
        usleep(500_000)
        #expect(p.isRunning, "hold keeps the agent alive after the script ends")
        // every byte received lands in stdin.log, unmodified
        let bytes: [UInt8] = [0x78, 0x1b, 0x5b, 0x41, 0xc3, 0xa9, 0x00, 0x0d]
        stdin.fileHandleForWriting.write(Data(bytes))
        #expect(waitUntil { (FileManager.default.contents(atPath: dir + "/stdin.log")?.count ?? 0) >= bytes.count })
        #expect(Array(FileManager.default.contents(atPath: dir + "/stdin.log") ?? Data()) == bytes)
    }

    @Test func nativeMarkerWhenNotAllowlistedAndPromptReadsStdin() throws {
        let rig = try Rig(policy: ClosurePolicy { _, _ in false })
        let sub = try rig.subscribe()
        let dir = try markerDir(); defer { try? FileManager.default.removeItem(atPath: dir) }
        let (p, stdin) = try launch("permission-fallthrough.jsonl", rig: rig, markers: dir)
        defer { p.terminate() }
        #expect(waitUntil { read(dir + "/native") != nil })
        #expect(read(dir + "/native") == "rm -rf build")
        #expect(read(dir + "/allowed") == nil)
        #expect(sub.pending(timeout: 0.5) == nil)
        usleep(300_000)
        #expect(p.isRunning, "native prompt blocks on stdin")
        stdin.fileHandleForWriting.write(Data("y\n".utf8))   // answers the native prompt; the script then finishes and exits
        let end = Date().addingTimeInterval(5)
        while p.isRunning, Date() < end { usleep(50_000) }
        #expect(!p.isRunning)
        #expect(read(dir + "/stdin.log") == "y\n")
    }

    @Test func withoutMarkerDirBehaviourIsUnchanged() throws {
        let rig = try Rig(policy: ClosurePolicy { _, _ in false })
        let p = Process(), o = Pipe()
        p.executableURL = URL(fileURLWithPath: Tools.fakeAgent)
        p.arguments = [scripts.appendingPathComponent("permission-fallthrough.jsonl").path, "--hook", Tools.hook]
        p.environment = ["WHEELHOUSE_SOCKET": rig.env.socket, "WHEELHOUSE_SESSION_ID": "s1", "HOME": rig.env.dir]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = o
        try p.run()
        let out = String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        #expect(out.contains("Allow Bash `rm -rf build`? [y/N]") && out.contains("(no input)"))
    }
}
