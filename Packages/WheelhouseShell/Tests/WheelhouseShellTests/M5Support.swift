import Testing
import SwiftUI
import Foundation
import WheelhouseCore
@testable import WheelhouseShell

// Shared helpers for the M5 acceptance tests (docs/contracts/m5.md section 7). No network, no real agent.

let t0 = Date(timeIntervalSince1970: 1_900_000_000)   // fixed instant, far from "now": every clock below is injected
final class TestClock: @unchecked Sendable {
    var now: Date
    init(_ d: Date = t0) { now = d }
    func advance(_ s: TimeInterval) { now = now.addingTimeInterval(s) }
}
let gradleCmd = #"./gradlew :payments:test --tests "*BioKycCallback*""#

func pending(_ id: String = "a1", session: String = "s1", cmd: String = gradleCmd, cwd: String? = "/work/pay", expires: Int? = nil, shown: Date = t0) -> PendingApproval {
    PendingApproval(id: id, sessionId: session, command: cmd, cwd: cwd, expiresAt: expires ?? Int(t0.timeIntervalSince1970) + 28, shownAt: shown)
}
func needsItem(_ id: String, project: String = "P", reason: String = "Permission · x", since: Int = 100) -> SidebarSnapshot.NeedsYouItem {
    .init(id: id, projectId: "proj-\(id)", projectName: project, reason: reason, since: since)
}

extension ShellEnv {
    /// A running session (tracked by the manager, terminal started through the recording backend) selected in the centre.
    @discardableResult func runSession(project: String = "p1") throws -> String {
        let id = try #require(manager.newSession(projectId: project, agent: .other))
        model.refresh()
        if model.selectedProjectID == project { model.select(tab: .session(id)) }
        return id
    }
    /// What wheelhoused writes for a permission wait: state waiting + the needsPermission event with the full raw command.
    func wait(_ id: String, tool: String = "Bash", command: String?, at: Int? = nil) throws {
        let ts = at ?? t0Int + 600
        var body: [String: String] = ["tool": tool]; if let command { body["command"] = command }
        let json = String(decoding: try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]), as: UTF8.self)
        try store.recordEvent(sessionId: id, kind: "needsPermission", payloadJSON: json, at: ts)
        try store.setSessionState(id: id, state: .waiting, reason: "Permission · " + (command ?? tool), at: ts)
        model.refresh()
    }
    var t0Int: Int { t0 }
}

/// Source files of the package under test, for the few structural guarantees SwiftUI keeps out of reach of unit tests
/// (key equivalents cannot be synthesised against an off-screen window; see M4cConfirmSheetTests).
enum SourceFiles {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/WheelhouseShell")
    static func text(_ relative: String) -> String { (try? String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)) ?? "" }
    static var all: [(name: String, text: String)] {
        let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        return (e?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }.map { ($0.lastPathComponent, (try? String(contentsOf: $0, encoding: .utf8)) ?? "") }
    }
}

// MARK: command bar fixtures
func proj(_ id: String, _ name: String, repo: String = "payments-service", active: Int = 100, state: SessionState = .idle, archived: Bool = false) -> IndexedProject {
    IndexedProject(id: id, name: name, repoName: repo, repoPath: "/code/" + repo, state: state, needsCount: 0, lastActiveAt: active, archived: archived, sessionCount: 0)
}
func sess(_ id: String, _ title: String, project: String = "p1", pname: String = "One", active: Int = 100, open: Bool = false) -> IndexedSession {
    IndexedSession(id: id, projectId: project, projectName: pname, title: title, agent: .claude, state: .idle, open: open, lastEventAt: active)
}
func needsRow(_ sid: String, project: String = "p1", pname: String = "One", title: String? = "Claude Code 1", approvable: Bool = false, cmd: String = "rm -rf build",
              since: Int = 100, expires: Int = 1_900_000_028) -> NeedsYouRow {
    let p = pending("pa-\(sid)", session: sid, cmd: cmd, expires: expires)
    let kind: NeedsYouRow.Kind = approvable ? .approvable(p) : .permission(PermissionRequestInfo(tool: "Bash", command: cmd, at: since))
    return NeedsYouRow(id: sid, projectId: project, projectName: pname, sessionTitle: title, kind: kind,
                       reasonText: (approvable ? "Can approve · " : "Permission · ") + cmd, since: since)
}
let claude = PickerAgent(id: .claude, name: "Claude Code", path: "/c", supportsBypass: true, bypassNote: "")
let codex = PickerAgent(id: .codex, name: "Codex", path: "/x", supportsBypass: true, bypassNote: "")
let pi = PickerAgent(id: .pi, name: "Pi", path: "/p", supportsBypass: false, bypassNote: "")

func ctx(live: [IndexedProject]? = nil, archived: [IndexedProject] = [], sessions: [IndexedSession] = [], needs: [NeedsYouRow] = [], selected: Int? = 0,
         agents: [PickerAgent]? = [claude, codex, pi], block: String? = nil, canCreate: Bool = true) -> CommandBarContext {
    let l = live ?? [proj("p1", "One", active: 300), proj("p2", "Two", active: 200), proj("p3", "Three", active: 100), proj("p4", "Four", active: 50)]
    return CommandBarContext(needsYou: needs, live: l, archived: archived, sessions: sessions, selected: selected.flatMap { l.indices.contains($0) ? l[$0] : nil },
                             agents: agents, sessionBlock: block, now: 1000, canCreateProject: canCreate)
}
func run(_ q: String, _ c: CommandBarContext, scope: CommandBarScope = .all, expanded: Set<CommandBarSection> = []) -> CommandBarResults {
    CommandBarEngine.results(query: q, scope: scope, context: c, expanded: expanded)
}
func run(_ c: CommandBarContext, expanded: Set<CommandBarSection> = []) -> CommandBarResults { run("", c, expanded: expanded) }
extension CommandBarResults {
    func section(_ s: CommandBarSection) -> [CommandBarItem] { sections.first { $0.0 == s }?.1 ?? [] }
    var sectionOrder: [CommandBarSection] { sections.map(\.0) }
}
