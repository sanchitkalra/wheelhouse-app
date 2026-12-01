import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseShell

// docs/contracts/m5.md 3.3 (mode selection, countdown, never clipped) and I1/I4.

@MainActor @Suite struct ApprovalBarModelTests {
    let e = Int(t0.timeIntervalSince1970)
    func make(running: Bool = true, waiting: Bool = true, pending p: PendingApproval? = nil, request: PermissionRequestInfo? = nil,
              timedOut: Bool = false, now: Date = t0) -> ApprovalBarContent? {
        ApprovalBarContent.make(sessionId: "s1", running: running, waiting: waiting, pending: p, request: request, timedOut: timedOut, now: now)
    }
    let bash = PermissionRequestInfo(tool: "Bash", command: "rm -rf build", at: 1)

    @Test func approveModeWhenAPendingExists() throws {
        let c = try #require(make(pending: pending(cwd: "/w/p")))
        #expect(c.approvable?.id == "a1" && c.title == "Allowlisted command" && c.cwd == "/w/p" && c.rawCommand == gradleCmd)
        #expect(!c.canAlwaysAllow, "Always allow lives in review mode only")
    }

    @Test func reviewModeForWaitingBashWithACommand() throws {
        let c = try #require(make(request: bash))
        #expect(c.approvable == nil, "I4: no Approve control without a pending approval")
        #expect(c.title == "Permission needed" && c.rawCommand == "rm -rf build" && c.canAlwaysAllow)
        if case .review(let cmd, let timedOut) = c.mode { #expect(cmd == "rm -rf build" && !timedOut) } else { Issue.record("expected review") }
    }

    @Test func afterATimeoutTheTitleSaysNotApprovedInTime() throws {
        let c = try #require(make(request: bash, timedOut: true))
        #expect(c.title == "Not approved in time" && c.approvable == nil)
        // an approval whose local expiry passed (wheelhoused's push is late) is review mode too
        let late = try #require(make(pending: pending(expires: e - 1), now: t0))
        #expect(late.approvable == nil && late.title == "Not approved in time" && late.rawCommand == gradleCmd)
        let atExpiry = try #require(make(pending: pending(expires: e), now: t0))
        #expect(atExpiry.approvable == nil, "at expiresAt the bar is review mode")
        let before = try #require(make(pending: pending(expires: e + 1), now: t0))
        #expect(before.approvable != nil)
    }

    @Test func noBarCases() {
        #expect(make(waiting: false, request: bash) == nil, "not waiting: no bar")
        #expect(make(request: nil) == nil, "waiting with no known request: no bar")
        #expect(make(request: .init(tool: "Edit", command: nil, at: 1)) == nil, "only Bash is ever shown")
        #expect(make(request: .init(tool: "Bash", command: nil, at: 1)) == nil, "no command to show")
        #expect(make(running: false, pending: pending(), request: bash) == nil, "hidden for non-running sessions")
        #expect(make(running: false, request: bash) == nil)
    }

    @Test func nonBashPendingStillNeverApproves() {
        // the center only holds Bash pendings (I1) but even a request-only Edit wait must not produce an approve control
        for tool in ["Edit", "Write", "WebFetch", "bash", ""] {
            #expect(make(request: .init(tool: tool, command: "x", at: 1))?.approvable == nil)
        }
    }

    @Test func countdownText() {
        let now = t0
        #expect(ApprovalBarContent.countdown(expiresAt: e + 24, now: now) == "Asks in terminal in 24s")
        #expect(ApprovalBarContent.countdown(expiresAt: e + 1, now: now) == "Asks in terminal in 1s")
        #expect(ApprovalBarContent.countdown(expiresAt: e + 24, now: now.addingTimeInterval(0.4)) == "Asks in terminal in 24s", "rounds up, never shows 0 early")
        #expect(ApprovalBarContent.countdown(expiresAt: e, now: now) == "Asks in terminal in 0s")
        #expect(ApprovalBarContent.countdown(expiresAt: e - 5, now: now) == "Asks in terminal in 0s", "never negative")
    }

    @Test func longAndMultiLineCommandsAreNeverClippedInApproveMode() throws {
        let long = String(repeating: "x", count: 4096)
        let multi = (1...60).map { "echo line \($0)" }.joined(separator: "\n")
        for raw in [long, multi, "a\r\nb\u{202E}c"] {
            let c = try #require(make(pending: pending(cmd: raw)))
            #expect(c.rawCommand == raw, "the raw command is exactly what wheelhoused sent")
            let d = CommandDisplay.sanitize(c.rawCommand ?? "", flavour: .approve)
            #expect(d.clippedScalars == 0, "approve flavour never clips")
        }
        #expect(CommandDisplay.sanitize(multi, flavour: .approve).lineCount == 60)
    }

    @Test func alwaysAllowOnlyWhenTheCommandIsValid() throws {
        #expect(try #require(make(request: bash)).canAlwaysAllow)
        for bad in ["", "   ", "a\u{200B}b", "a\u{202E}b", "a\0b", String(repeating: "x", count: 4097)] {
            let c = make(request: .init(tool: "Bash", command: bad, at: 1))
            #expect(c == nil || c?.canAlwaysAllow == false, "invalid command \(bad.prefix(5).debugDescription)")
        }
        #expect(try #require(make(request: .init(tool: "Bash", command: "echo a\necho b", at: 1))).canAlwaysAllow, "newline is fine")
    }

    @Test func announcementCopy() throws {
        let c = try #require(make(pending: pending(cmd: "ls\nrm x")))
        #expect(c.announcement(sessionTitle: "Claude Code 2") == "Approval needed in Claude Code 2: ls ⏎ rm x. Option command return approves.")
        let hostile = try #require(make(pending: pending(cmd: "a\u{202E}b")))
        #expect(!hostile.announcement(sessionTitle: "S").contains("\u{202E}"), "VoiceOver text is sanitised")
    }

    @Test func approveBarSourceHasTheContractIdentifiers() {
        let src = SourceFiles.text("Approvals/ApprovalBar.swift")
        // the identifier must be live code, not inside a `//` comment
        func live(_ text: String, _ id: String) -> Bool {
            text.split(separator: "\n").contains { line in
                guard let r = line.range(of: "accessibilityIdentifier(\"\(id)\")") else { return false }
                return !(line[..<r.lowerBound].contains("//"))
            }
        }
        for id in ["approvalBar", "approvalCommand", "approveButton", "reviewButton"] { #expect(live(src, id), Comment(rawValue: "accessibility identifier \(id) is applied")) }
        let rules = SourceFiles.text("Approvals/ApprovalRulesSheet.swift")
        #expect(rules.contains("\"rulesSheet\""))
        #expect(src.contains("Review hands this to Claude's own prompt. Wheelhouse never denies."))
        #expect(src.contains("Claude is asking for permission."))
    }
}
