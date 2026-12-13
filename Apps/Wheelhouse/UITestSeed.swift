#if DEBUG
import Foundation
import WheelhouseCore

/// `WHEELHOUSE_UITEST_SEED=<name>` (DEBUG only): fills a fresh temp DB for the XCUITests. Always seeds repo `payments-service`
/// (a temp dir) and project `Bio-KYC retry flow`; `approvals` also adds the allowlist rule the fake-agent script asks for.
enum UITestSeed {
    static let rule = #"./gradlew :payments:test --tests "*BioKycCallback*""#
    private static func git(_ dir: String, _ args: String...) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git"); p.arguments = ["-C", dir] + args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
    }
    static func apply(_ name: String, to store: WheelhouseStore) {
        let now = Int(Date().timeIntervalSince1970)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wheelhouse-uitest-\(getpid())/payments-service", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            git(dir.path, "init", "-q", "-b", "main")   // a real main checkout: throwaway sessions need branch/dirty status
            let repo = Repo(id: "uitest-repo", name: "payments-service", path: dir.path, createdAt: now)
            try store.insert(repo)
            try store.insert(Project(id: "uitest-project", repoId: repo.id, name: "Bio-KYC retry flow", createdAt: now, lastActiveAt: now))
            if name == "approvals" { try store.addApprovalRule(command: rule, id: "uitest-rule", now: now) }
        } catch { NSLog("WHEELHOUSE_UITEST_SEED failed: \(error)") }
    }
}
#endif
