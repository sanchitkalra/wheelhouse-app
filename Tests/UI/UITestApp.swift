import XCTest
import Foundation

/// Launches Wheelhouse with a throwaway DB, a short socket path, the built helpers and a fake-agent script (docs/contracts/m5.md 4.3).
/// Nothing here touches ~/Library/Application Support/Wheelhouse* or ~/.claude: every path is a fresh temp dir.
@MainActor final class UITestApp {
    let app = XCUIApplication()
    let dir: String, markers: String, log: String, socketDir: String
    var stdinLog: String { markers + "/stdin.log" }

    static let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    /// Built products directory: the runner lives in <Products>/WheelhouseUITests-Runner.app/Contents/PlugIns/WheelhouseUITests.xctest.
    static var products: URL {
        var u = Bundle(for: UITestApp.self).bundleURL
        while u.path != "/" { if FileManager.default.fileExists(atPath: u.appendingPathComponent("wheelhoused").path) { return u }; u.deleteLastPathComponent() }
        return repoRoot.appendingPathComponent(".build/xcode/Build/Products/Debug")
    }

    /// seed: WHEELHOUSE_UITEST_SEED name ("approvals" adds the allowlist rule). script: file name under Tools/fake-agent/scripts.
    init(seed: String = "approvals", script: String = "idle-hold.jsonl", approvalTimeout: String? = nil, autostart: Bool = true) throws {
        let id = String(UUID().uuidString.prefix(8))
        dir = NSTemporaryDirectory() + "hu-db-\(id)"; markers = dir + "/markers"; log = dir + "/log.jsonl"
        socketDir = NSTemporaryDirectory() + "hu-\(id)"   // the sandboxed runner cannot create dirs in /private/tmp; unix socket paths must stay under 104 bytes
        try FileManager.default.createDirectory(atPath: markers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: socketDir, withIntermediateDirectories: true)
        let p = Self.products.path
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-AppleLanguages", "(en)"]
        var e: [String: String] = [
            "WHEELHOUSE_DB": dir + "/wheelhouse.sqlite", "WHEELHOUSE_SOCKET": socketDir + "/s.sock", "WHEELHOUSE_WHEELHOUSED": p + "/wheelhoused",
            "WHEELHOUSE_HOOK": p + "/wheelhouse-hook", "WHEELHOUSE_FAKE_AGENT": p + "/fake-agent",
            "WHEELHOUSE_FAKE_SCRIPT": Self.repoRoot.appendingPathComponent("Tools/fake-agent/scripts/" + script).path,
            "WHEELHOUSE_FAKE_MARKER_DIR": markers, "WHEELHOUSE_LOG": log, "WHEELHOUSE_UITEST_SEED": seed,
        ]
        if autostart { e["WHEELHOUSE_DEBUG_AUTOSTART"] = "1" }
        if let approvalTimeout { e["WHEELHOUSE_APPROVAL_TIMEOUT"] = approvalTimeout }
        app.launchEnvironment = e
    }
    deinit { try? FileManager.default.removeItem(atPath: dir); try? FileManager.default.removeItem(atPath: socketDir) }

    static func launch(seed: String = "approvals", script: String = "idle-hold.jsonl", approvalTimeout: String? = nil, autostart: Bool = true) throws -> UITestApp {
        let a = try UITestApp(seed: seed, script: script, approvalTimeout: approvalTimeout, autostart: autostart)
        a.app.launch()
        return a
    }

    // MARK: queries
    func el(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    func marker(_ name: String) -> String? { try? String(contentsOfFile: markers + "/" + name, encoding: .utf8) }
    var stdinBytes: Data { FileManager.default.contents(atPath: stdinLog) ?? Data() }
    var logText: String { (try? String(contentsOfFile: log, encoding: .utf8)) ?? "" }

    /// The fake agent is up once it has created stdin.log; focus needs a beat after that.
    func waitForTerminal(_ t: XCTestCase, timeout: TimeInterval = 20) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end, !FileManager.default.fileExists(atPath: stdinLog) { Thread.sleep(forTimeInterval: 0.1) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: stdinLog), "the fake agent never started")
        Thread.sleep(forTimeInterval: 1.5)
    }
    func wait(_ timeout: TimeInterval, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if cond() { return true }; Thread.sleep(forTimeInterval: 0.1) }
        return cond()
    }
    func key(_ k: String, _ m: XCUIElement.KeyModifierFlags = []) { app.typeKey(k, modifierFlags: m) }
    func openBar() { key("k", .command) }
}
