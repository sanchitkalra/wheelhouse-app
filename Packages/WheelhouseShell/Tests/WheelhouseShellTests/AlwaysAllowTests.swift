import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseShell

// docs/contracts/m5.md 3.4 and I7: a rule is created only after an explicit confirmation, only from a valid exact string.

@MainActor @Suite struct AlwaysAllowTests {
    func env(command: String?, tool: String = "Bash") throws -> (ShellEnv, String) {
        let e = try ShellEnv()
        let s1 = try e.runSession()
        try e.wait(s1, tool: tool, command: command)
        return (e, s1)
    }

    @Test func requestAloneCreatesNoRule() throws {
        let (e, s1) = try env(command: gradleCmd)
        #expect(e.model.canAlwaysAllowSelected)
        e.model.requestAlwaysAllow()
        let req = try #require(e.model.alwaysAllow)
        #expect(req.sessionId == s1 && req.command == gradleCmd && req.failure == nil)
        #expect(try e.store.approvalRules().isEmpty, "I7: opening the sheet is not creating the rule")
        #expect(e.model.modalOpen && e.model.keyContext == .sheet)
    }

    @Test func confirmAddsTheExactRawRule() throws {
        let raw = "echo caf\u{E9}  \"x\"\n second "
        let (e, _) = try env(command: raw)
        e.model.requestAlwaysAllow()
        e.model.confirmAlwaysAllow()
        #expect(e.model.alwaysAllow == nil)
        let rules = try e.store.approvalRules()
        #expect(rules.count == 1 && rules[0].tool == "Bash" && Array(rules[0].pattern.utf8) == Array(raw.utf8), "raw bytes, not the sanitised text")
        #expect(ApprovalRules.match(rules, tool: "Bash", command: raw) != nil)
        // confirming twice is idempotent
        e.model.requestAlwaysAllow(); e.model.confirmAlwaysAllow()
        #expect(try e.store.approvalRules().count == 1)
    }

    @Test func cancelCreatesNothing() throws {
        let (e, _) = try env(command: gradleCmd)
        e.model.requestAlwaysAllow()
        e.model.cancelAlwaysAllow()
        #expect(e.model.alwaysAllow == nil)
        #expect(try e.store.approvalRules().isEmpty)
        #expect(!e.model.modalOpen)
    }

    @Test func validationErrorsShowCopyAndNeverCreate() throws {
        let cases: [(String, ApprovalRuleError)] = [
            ("a\u{200B}b", .containsInvisible), ("a\u{202E}b", .containsInvisible), ("a\0b", .containsNUL),
            (String(repeating: "x", count: 4097), .tooLong(bytes: 4097)), ("   ", .empty),
        ]
        for (cmd, err) in cases {
            let (e, _) = try env(command: cmd)
            e.model.requestAlwaysAllow()
            let req = e.model.alwaysAllow
            if cmd == "   " { _ = req; continue }   // a blank command is not a Bash wait with a command worth a sheet; covered by the store test
            #expect(req?.failure == err.message, "copy for \(err)")
            e.model.confirmAlwaysAllow()
            #expect(try e.store.approvalRules().isEmpty, "a refused command never becomes a rule")
            #expect(e.model.alwaysAllow?.failure == err.message, "the sheet stays up showing the reason")
            #expect(!e.model.canAlwaysAllowSelected)
        }
    }

    @Test func notAvailableWithoutAValidBashPermissionWait() throws {
        // Edit request
        var (e, _) = try env(command: nil, tool: "Edit")
        #expect(!e.model.canAlwaysAllowSelected)
        e.model.requestAlwaysAllow(); #expect(e.model.alwaysAllow == nil)
        // session not waiting
        (e, _) = try env(command: "ls")
        let id = try #require(e.manager.sessions.keys.first)
        try e.store.setSessionState(id: id, state: .working, reason: nil, at: e.t0Int + 900)
        e.model.refresh()
        #expect(!e.model.canAlwaysAllowSelected)
    }

    /// m5.md 3.3: the bar is "never for `Asked:` waits". Sequence: permission prompt answered natively (no hook fires for that), then
    /// Claude asks a question (Notification -> needsInput). Nothing resets `latestPermissionRequest` in between, so the stale
    /// permission request is still "latest" while the session now waits on a question.
    @Test func askedWaitNeverOffersAlwaysAllow() throws {
        let (e, s1) = try env(command: "ls")
        try e.store.recordEvent(sessionId: s1, kind: "needsInput", payloadJSON: #"{"reason":"ok?"}"#, at: e.t0Int + 900)
        try e.store.setSessionState(id: s1, state: .waiting, reason: "Asked: ok?", at: e.t0Int + 900)
        e.model.refresh()
        #expect(e.model.needsYouRows.first?.reasonText == "Asked: ok?")
        #expect(!e.model.canAlwaysAllowSelected, "an Asked wait must not offer a rule for the previous, already answered command")
        e.model.requestAlwaysAllow()
        #expect(e.model.alwaysAllow == nil)
    }

    @Test func nonASCIIWarningCount() throws {
        let (e, _) = try env(command: "echo caf\u{E9} \u{0440}m")
        e.model.requestAlwaysAllow()
        let req = try #require(e.model.alwaysAllow)
        #expect(req.display.nonASCIICount == 2)
        #expect(AlwaysAllowSheet.body.contains("Anything that differs"))
        let plain = AlwaysAllowRequest(sessionId: "s", command: "ls")
        #expect(plain.display.nonASCIICount == 0)
        #expect(SourceFiles.text("Approvals/AlwaysAllowSheet.swift").contains("Contains \\(d.nonASCIICount) non-ASCII characters. Check them carefully."))
    }

    @Test func contractCopy() {
        #expect(AlwaysAllowSheet.body == "Wheelhouse will offer one-key approval whenever Claude asks to run exactly this command, in any folder. Anything that differs, even by a space, still goes to Claude's own prompt. This request still needs your answer in the terminal.")
        let src = SourceFiles.text("Approvals/AlwaysAllowSheet.swift")
        #expect(src.contains("\"Always allow this exact command?\"") && src.contains("confirmTitle: \"Always allow\""))
        #expect(src.contains("destructive: true"), "destructive semantics: Cancel is the ↩ default, confirm needs a click or ⌘↩")
        #expect(src.contains("showsConfirm: request.failure == nil"), "validation failures show no confirm button")
    }

    @Test func returnIsCancelOnADestructiveConfirmSheet() {
        // SwiftUI key equivalents cannot be synthesised against an off-screen window (see M4cConfirmSheetTests): structural check.
        let src = SourceFiles.text("ConfirmSheet.swift")
        let destructive = src.components(separatedBy: "if destructive {")[1].components(separatedBy: "} else {")[0]
        #expect(destructive.contains("Button(cancelTitle, action: onCancel).keyboardShortcut(.defaultAction)"))
        #expect(destructive.contains("keyboardShortcut(.return, modifiers: .command)"), "confirm = ⌘↩")
        #expect(!destructive.contains("Button(confirmTitle, action: onConfirm).keyboardShortcut(.defaultAction)"))
    }

    @Test func goMenuEntryPointExistsAndNoCommandBarEntryPoint() {
        // contract 3.4: entry points are the bar ⋯ and the Go menu only; never the command bar
        let menu = SourceFiles.text("ShellCommands.swift")
        #expect(menu.contains("Always Allow This Command…"))
        let bar = SourceFiles.all.filter { $0.name.hasPrefix("CommandBar") || $0.name.hasPrefix("ShellModel+CommandBar") }
        #expect(!bar.contains { $0.text.contains("requestAlwaysAllow") || $0.text.contains("addApprovalRule") }, "no rule creation from the command bar")
    }
}
