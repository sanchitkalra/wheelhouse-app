import Testing
import Foundation
import GRDB
@testable import WheelhouseCore
import WheelhouseAgents
@testable import WheelhouseShell

// Helpers for the M-T acceptance tests (docs/contracts/mt.md section 8). Fake git, in-memory store, recording terminal backend.

let twID = "throwaway:r1"   // r1 = "pay" at /code/pay in ShellEnv

extension ShellEnv {
    /// The repo's throwaway row written straight through the store (what the picker flow does after an agent is chosen).
    @discardableResult func makeThrowaway(repo: String = "r1") throws -> String {
        let p = try store.ensureThrowaway(repoId: repo, now: t0 + 60)
        model.refresh()
        return p.id
    }
    /// Agents the picker offers (the fake agent is added in debug builds).
    func detectAgents() { model.installedAgents = [.claude: "/bin/claude", .pi: "/bin/pi"] }
    func rowCount() throws -> Int { try store.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM projects WHERE id LIKE 'throwaway:%'") ?? -1 } }
    var allSessionCount: Int { (try? store.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM sessions") ?? -1 }) ?? -1 }
}

/// Throwaway-wrapped `until`: polls the main actor (spawned tasks run on it).
@MainActor func eventually(_ cond: @MainActor () -> Bool) async -> Bool { await waitUntil(cond); return cond() }

extension ShellEnv {
    /// GRDB observation delivers snapshots asynchronously and can land after a manual `refresh()` with an older state; async tests that
    /// yield to the main actor call this after writing, so a stale delivery cannot undo a selection made right afterwards.
    func settle() async { try? await Task.sleep(for: .milliseconds(200)); model.refresh() }
}

extension ShellEnv {
    /// `select(projectID:)` that survives a late, older observation snapshot (it resets an unknown selection to the default one):
    /// reselect until the selection has held across two observation turns.
    func selectStably(_ id: String) async {
        for _ in 0..<20 {
            model.select(projectID: id)
            try? await Task.sleep(for: .milliseconds(60))
            if model.selectedProjectID == id { try? await Task.sleep(for: .milliseconds(60)); if model.selectedProjectID == id { return } }
        }
    }
}
