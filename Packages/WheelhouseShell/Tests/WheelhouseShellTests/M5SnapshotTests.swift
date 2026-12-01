import Testing
import SwiftUI
import Foundation
import WheelhouseCore
import WheelhouseUI
@testable import WheelhouseShell

// docs/contracts/m5.md 7 "Snapshots": rendered through WheelhouseSnapshot.render (views switch to a static layout when wheelhouseFreezeMotion is on).
// ui-polisher compares command-bar-* to design/3-palette.png and approval-bar-* to the pane in design/2-split.png.

@MainActor @Suite(.serialized) struct M5SnapshotTests {
    static let now = 1_800_000_000
    func save(_ png: Data, _ name: String) throws {
        let dir = WheelhouseSnapshot.outputDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent(name))
        #expect(png.count > 10_000, "\(name) is \(png.count) bytes")
    }
    static func scheme(_ s: String) -> ColorScheme { s == "dark" ? .dark : .light }

    // MARK: command bar over the frame-2 fixture (1440 x 900)
    func shell() -> ShellModel {
        let name = "wheelhouse.snap.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name) ?? .standard
        d.removePersistentDomain(forName: name)
        let model = ShellModel(defaults: d, sessions: StaticSession.samples, snapshot: .sample(now: Self.now), now: Self.now)
        model.layout.dockOpen = true; model.layout.readerOpen = false
        model.center = CenterLayout(tabs: [.session("s1"), .session("s2"), .session("s3")], panes: [.session("s1"), .session("sub1")])
        return model
    }
    func fixtureContext(approvable: Bool = true) -> CommandBarContext {
        let snap = SidebarSnapshot.sample(now: Self.now)
        let live = snap.groups.flatMap { g in g.live.map { IndexedProject(id: $0.id, name: $0.project.name, repoName: g.repo.name, repoPath: g.repo.path, state: $0.state,
                                                                           needsCount: $0.needsCount, lastActiveAt: $0.project.lastActiveAt, sessionCount: 2) } }
        let exp = Self.now + 24
        let p = PendingApproval(id: "a1", sessionId: "s-kyc", command: #"./gradlew :payments:test --tests "*BioKycCallback*""#, cwd: "/code/wt/p-kyc", expiresAt: exp, shownAt: Date())
        let rows = [
            NeedsYouRow(id: "s-kyc", projectId: "p-kyc", projectName: "Bio-KYC retry flow", sessionTitle: "Claude Code 1",
                        kind: approvable ? .approvable(p) : .permission(PermissionRequestInfo(tool: "Bash", command: p.command, at: Self.now)),
                        reasonText: (approvable ? "Can approve · " : "Permission · ") + p.command, since: Self.now),
            NeedsYouRow(id: "s-journey", projectId: "p-journey", projectName: "Journey status API", sessionTitle: "Claude Code 2",
                        kind: .permission(PermissionRequestInfo(tool: "Bash", command: "git push origin journey-status", at: Self.now - 180)),
                        reasonText: "Permission · git push origin journey-status", since: Self.now - 180),
        ]
        return CommandBarContext(needsYou: rows, live: live, archived: [IndexedProject(id: "a1", name: "Settlement retry rewrite", repoName: "payments-service", lastActiveAt: Self.now - 90 * 86400, archived: true, sessionCount: 9),
                                                                        IndexedProject(id: "a2", name: "KYC document upload", repoName: "onboarding-api", lastActiveAt: Self.now - 120 * 86400, archived: true, sessionCount: 4)],
                                 sessions: [IndexedSession(id: "x1", projectId: "p-kyc", projectName: "Bio-KYC retry flow", title: "Backoff schedule for callbacks", agent: .claude, lastEventAt: Self.now - 3600)],
                                 selected: live.first, agents: [claude, codex, pi], now: Self.now)
    }
    func barOverShell(_ bar: CommandBarModel, scheme: ColorScheme) throws -> Data {
        let v = ZStack(alignment: .top) {
            RootShell(model: shell(), fixtureContent: true)
            Color.black.opacity(scheme == .dark ? 0.35 : 0.12)
            CommandBarView(model: bar).padding(.top, 88).shadow(radius: 24, y: 8)
        }
        return try WheelhouseSnapshot.render(v, size: CGSize(width: 1440, height: 900), scheme: scheme)
    }
    func bar(query: String = "", approvable: Bool = true, highlight: String? = nil) -> CommandBarModel {
        let m = CommandBarModel(context: fixtureContext(approvable: approvable)); m.open()
        if !query.isEmpty { m.handle(.text(query)) }
        if let h = highlight { m.highlight(id: h) }
        return m
    }

    @Test(arguments: ["dark", "light"]) func commandBarEmpty(s: String) throws {
        try save(try barOverShell(bar(), scheme: Self.scheme(s)), "command-bar-empty-\(s).png")
    }
    @Test func commandBarApproveRow() throws {
        let m = bar(highlight: "needs:s-kyc")
        #expect(m.highlighted?.badge == "allowlisted")
        try save(try barOverShell(m, scheme: .dark), "command-bar-approve-row-dark.png")
    }
    @Test func commandBarTyping() throws {
        let m = bar(query: "kyc")
        #expect(!m.items.isEmpty)
        try save(try barOverShell(m, scheme: .dark), "command-bar-typing-dark.png")
    }
    @Test func commandBarArchived() throws {
        let m = bar(query: "retry")
        #expect(m.items.contains { $0.badge == "Archived" })
        try save(try barOverShell(m, scheme: .dark), "command-bar-archived-dark.png")
    }
    @Test func commandBarTodo() throws {
        let m = bar(); m.highlight(id: "action:addTodo"); m.handle(.return); m.handle(.text("Idempotency key on CUB webhook"))
        #expect(m.isTodoMode)
        try save(try barOverShell(m, scheme: .dark), "command-bar-todo-dark.png")
    }
    @Test func darkAndLightDiffer() throws {
        #expect(try barOverShell(bar(), scheme: .dark) != barOverShell(bar(), scheme: .light))
    }

    // MARK: approval bar (pane-sized, over frame-2 transcript content)
    func paneContent(_ c: ApprovalBarContent, now: Date, scheme: ColorScheme) throws -> Data {
        let v = ZStack(alignment: .top) {
            TranscriptFixture()
            ApprovalBarView(content: c, now: now, sessionTitle: "Claude Code 1", actions: ApprovalBarActions())
        }
        return try WheelhouseSnapshot.render(v, size: CGSize(width: 720, height: 460), scheme: scheme)
    }
    let shown = Date(timeIntervalSince1970: Double(M5SnapshotTests.now))
    func approveContent(_ cmd: String = #"./gradlew :payments:test --tests "*BioKycCallback*""#) -> ApprovalBarContent {
        let p = PendingApproval(id: "a1", sessionId: "s1", command: cmd, cwd: "/Users/dev/code/payments-service/worktrees/bio-kyc-retry", expiresAt: Self.now + 24, shownAt: shown.addingTimeInterval(-5))
        return ApprovalBarContent(mode: .approve(p), sessionId: "s1", cwd: p.cwd)
    }
    @Test(arguments: ["dark", "light"]) func approvalBarApprove(s: String) throws {
        let c = approveContent()
        #expect(c.approvable != nil)
        try save(try paneContent(c, now: shown, scheme: Self.scheme(s)), "approval-bar-approve-\(s).png")
    }
    @Test func approvalBarReview() throws {
        let c = ApprovalBarContent(mode: .review(command: "rm -rf build && ./gradlew clean", timedOut: false), sessionId: "s1", cwd: nil)
        #expect(c.approvable == nil)
        try save(try paneContent(c, now: shown, scheme: .dark), "approval-bar-review-dark.png")
    }
    @Test func approvalBarLongCommand() throws {
        let long = (1...14).map { "echo \"step \($0): ./gradlew :payments:test --tests '*BioKycCallback*' --info\"" }.joined(separator: " && \\\n  ")
        let c = approveContent(long)
        #expect(CommandDisplay.sanitize(long, flavour: .approve).clippedScalars == 0)
        try save(try paneContent(c, now: shown, scheme: .dark), "approval-bar-long-command-dark.png")
    }
    @Test func approveAndReviewRenderDifferently() throws {
        let a = try paneContent(approveContent(), now: shown, scheme: .dark)
        let r = try paneContent(ApprovalBarContent(mode: .review(command: "rm -rf build", timedOut: true), sessionId: "s1", cwd: nil), now: shown, scheme: .dark)
        #expect(a != r)
    }

    // MARK: sheets
    func rulesModel(empty: Bool) -> ApprovalRulesModel {
        let n = ApprovalRulesModelTests.nov20
        let rules = empty ? [] : [
            ApprovalRule(id: "1", pattern: #"./gradlew :payments:test --tests "*BioKycCallback*""#, createdAt: n, lastUsedAt: n + 3600, useCount: 3),
            ApprovalRule(id: "2", pattern: "git status", createdAt: n - 86400),
            ApprovalRule(id: "3", pattern: "npm run lint -- --fix\nnpm test", createdAt: n - 5 * 86400, lastUsedAt: n - 3600, useCount: 1),
        ]
        let m = ApprovalRulesModel(load: { rules }, remove: { _ in }, now: { n + 7200 }); m.selectedID = rules.first?.id
        return m
    }
    @Test(arguments: ["dark", "light"]) func rulesSheet(s: String) throws {
        let png = try WheelhouseSnapshot.render(ApprovalRulesSheet(model: rulesModel(empty: false), onDone: {}), size: CGSize(width: 480, height: 420), scheme: Self.scheme(s))
        try save(png, "rules-sheet-\(s).png")
    }
    @Test func rulesSheetEmpty() throws {
        let m = rulesModel(empty: true); #expect(m.isEmpty)
        try save(try WheelhouseSnapshot.render(ApprovalRulesSheet(model: m, onDone: {}), size: CGSize(width: 480, height: 420), scheme: .dark), "rules-sheet-empty-dark.png")
    }
    @Test func alwaysAllowSheet() throws {
        let req = AlwaysAllowRequest(sessionId: "s1", command: "echo caf\u{E9} \u{200B}&& rm -rf build")
        #expect(req.display.nonASCIICount > 0)
        try save(try WheelhouseSnapshot.render(AlwaysAllowSheet(request: req, onCancel: {}, onConfirm: {}), size: CGSize(width: 480, height: 420), scheme: .dark), "always-allow-sheet-dark.png")
        var bad = req; bad.failure = ApprovalRuleError.containsInvisible.message
        #expect(try WheelhouseSnapshot.render(AlwaysAllowSheet(request: bad, onCancel: {}, onConfirm: {}), size: CGSize(width: 480, height: 420), scheme: .dark) != WheelhouseSnapshot.render(AlwaysAllowSheet(request: req, onCancel: {}, onConfirm: {}), size: CGSize(width: 480, height: 420), scheme: .dark))
    }
}
