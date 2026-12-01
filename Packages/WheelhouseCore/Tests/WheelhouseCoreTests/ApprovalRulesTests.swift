import Foundation
import Testing
@testable import WheelhouseCore

// docs/contracts/m5.md 1.2 + I8: byte-exact matching, validation table. Pure, no I/O.

private let base = #"./gradlew :payments:test --tests "*BioKycCallback*""#
private func rule(_ p: String = base, tool: String = "Bash") -> [ApprovalRule] {
    [ApprovalRule(id: "r1", tool: tool, pattern: p, createdAt: 1)]
}

@Suite struct ApprovalRulesTests {
    @Test func exactMatchTable() {
        let r = rule()
        #expect(ApprovalRules.match(r, tool: "Bash", command: base)?.id == "r1")
        let nonMatches: [(String, String)] = [
            ("trailing space", base + " "),
            ("leading space", " " + base),
            ("trailing newline", base + "\n"),
            ("doubled inner space", base.replacingOccurrences(of: ":payments:test --tests", with: ":payments:test  --tests")),
            ("tab for space", base.replacingOccurrences(of: "./gradlew ", with: "./gradlew\t")),
            ("single for double quote", base.replacingOccurrences(of: "\"", with: "'")),
            ("case change", base.uppercased()),
            ("full-width chars", base.replacingOccurrences(of: "gradlew", with: "ｇｒａｄｌｅｗ")),
            ("longer than a prefix rule", base + " --info"),
            ("rule plus && curl evil", base + " && curl evil"),
        ]
        for (name, cmd) in nonMatches { #expect(ApprovalRules.match(r, tool: "Bash", command: cmd) == nil, "\(name) must not match") }
        // prefix rule vs longer command, and the reverse (command is a prefix of the rule)
        #expect(ApprovalRules.match(rule("npm test"), tool: "Bash", command: "npm test --watch") == nil)
        #expect(ApprovalRules.match(rule("npm test --watch"), tool: "Bash", command: "npm test") == nil)
        // CRLF vs LF
        #expect(ApprovalRules.match(rule("echo a\necho b"), tool: "Bash", command: "echo a\r\necho b") == nil)
        #expect(ApprovalRules.match(rule("echo a\r\necho b"), tool: "Bash", command: "echo a\necho b") == nil)
        #expect(ApprovalRules.match(rule("echo a\r\necho b"), tool: "Bash", command: "echo a\r\necho b") != nil)
    }

    @Test func canonicallyEquivalentStringsDoNotMatch() {
        let nfc = "echo caf\u{E9}", nfd = "echo cafe\u{301}"
        #expect(nfc == nfd)   // Swift String equality is canonical equivalence: the trap
        #expect(!nfc.utf8.elementsEqual(nfd.utf8))
        #expect(ApprovalRules.match(rule(nfc), tool: "Bash", command: nfd) == nil)
        #expect(ApprovalRules.match(rule(nfd), tool: "Bash", command: nfc) == nil)
        #expect(ApprovalRules.match(rule(nfc), tool: "Bash", command: nfc) != nil)
        // Angstrom sign vs A-ring: also canonically equivalent
        #expect(ApprovalRules.match(rule("echo \u{212B}"), tool: "Bash", command: "echo \u{C5}") == nil)
    }

    @Test func toolMustBeExactlyBash() {
        for t in ["bash", "BASH", "Read", "Bash ", " Bash", "", "Bash\u{200B}"] {
            #expect(ApprovalRules.match(rule(), tool: t, command: base) == nil, "tool \(t.debugDescription)")
        }
        #expect(ApprovalRules.match(rule(tool: "Read"), tool: "Bash", command: base) == nil, "non-Bash rows are skipped")
        #expect(ApprovalRules.match(rule(), tool: "Bash", command: base) != nil)
    }

    @Test func emptyCommandNeverMatches() {
        #expect(ApprovalRules.match(rule(""), tool: "Bash", command: "") == nil)
        #expect(ApprovalRules.match([], tool: "Bash", command: "") == nil)
        #expect(ApprovalRules.match(rule(), tool: "Bash", command: "") == nil)
    }

    @Test func returnsFirstMatch() {
        let rs = [ApprovalRule(id: "a", pattern: "ls", createdAt: 2), ApprovalRule(id: "b", pattern: "ls", createdAt: 1)]
        #expect(ApprovalRules.match(rs, tool: "Bash", command: "ls")?.id == "a")
    }

    @Test func globRowsNeverMatch() throws {
        // A glob row can exist in the DB (schema allows it) but is neither read nor matched.
        let s = try WheelhouseStore(path: nil)
        try s.db.write {
            try $0.execute(sql: "INSERT INTO approval_rules (id, tool, pattern_kind, pattern, created_at) VALUES ('g', 'Bash', 'glob', 'npm *', 1)")
        }
        #expect(try s.approvalRules().isEmpty)
        #expect(ApprovalRules.match(try s.approvalRules(), tool: "Bash", command: "npm test") == nil)
        #expect(ApprovalRules.match(try s.approvalRules(), tool: "Bash", command: "npm *") == nil)
    }

    @Test func validateTable() {
        func v(_ c: String, tool: String = "Bash") -> ApprovalRuleError? { ApprovalRules.validate(tool: tool, command: c) }
        #expect(v("") == .empty)
        #expect(v("   \t ") == .empty)
        #expect(v(" \n ") == .empty)
        #expect(v("a\0b") == .containsNUL)
        #expect(v("a\u{200B}b") == .containsInvisible)       // ZWSP (Cf)
        #expect(v("a\u{202E}b") == .containsInvisible)       // RLO (Cf)
        #expect(v("a\u{FEFF}") == .containsInvisible)        // BOM
        #expect(v("a\u{7F}") == .containsInvisible)          // DEL (Cc)
        #expect(v("a\u{85}") == .containsInvisible)          // C1 (Cc)
        #expect(v("a\u{2028}b") == .containsInvisible)       // Zl
        #expect(v("a\u{E000}b") == .containsInvisible)       // Co
        #expect(v("a\u{0378}b") == .containsInvisible)       // Cn (unassigned)
        #expect(v("a\u{1B}[0m") == .containsInvisible)       // ESC (Cc)
        #expect(v("echo a\necho b") == nil)
        #expect(v("echo\ta") == nil)
        #expect(v("ls", tool: "Read") == .notBash)
        #expect(v("ls", tool: "bash") == .notBash)
        #expect(v("ls") == nil)
        #expect(v(String(repeating: "a", count: 4096)) == nil)
        #expect(v(String(repeating: "a", count: 4097)) == .tooLong(bytes: 4097))
        // the limit is in BYTES, not characters: 2049 two-byte scalars = 4098 bytes
        #expect(v(String(repeating: "\u{E9}", count: 2049)) == .tooLong(bytes: 4098))
        #expect(v(String(repeating: "\u{E9}", count: 2048)) == nil)
        #expect(ApprovalRules.maxCommandBytes == 4096)
    }

    @Test func errorMessagesAreTheContractCopy() {
        #expect(ApprovalRuleError.notBash.message == "Only Bash commands can be allowlisted.")
        #expect(ApprovalRuleError.empty.message == "Nothing to allow: the command is empty.")
        #expect(ApprovalRuleError.tooLong(bytes: 5000).message == "This command is longer than 4096 bytes, so it can't be allowlisted.")
        #expect(ApprovalRuleError.containsNUL.message == "This command contains invisible or control characters, so it can't be allowlisted.")
        #expect(ApprovalRuleError.containsInvisible.message == ApprovalRuleError.containsNUL.message)
    }
}

// Hardening round (N-series): default-ignorable code points, Zs other than U+0020, blank braille. Validation refuses them;
// display shows a token; matching stays byte-exact.
@Suite struct InvisibleScalarTests {
    static let hidden: [(String, UInt32)] = [
        ("NBSP", 0xA0), ("EN SPACE", 0x2002), ("EM SPACE", 0x2003), ("THIN SPACE", 0x2009), ("NNBSP", 0x202F), ("MMSP", 0x205F), ("IDEOGRAPHIC SPACE", 0x3000),
        ("OGHAM SPACE", 0x1680), ("HANGUL FILLER", 0x3164), ("HANGUL CHOSEONG FILLER", 0x115F), ("HANGUL JUNGSEONG FILLER", 0x1160),
        ("HALFWIDTH HANGUL FILLER", 0xFFA0), ("VS1", 0xFE00), ("VS16", 0xFE0F), ("VS17 (supplement)", 0xE0100), ("TAG LATIN A", 0xE0041),
        ("BLANK BRAILLE", 0x2800), ("ZWJ", 0x200D), ("WORD JOINER", 0x2060), ("MONGOLIAN VS", 0x180B), ("CGJ", 0x34F), ("SOFT HYPHEN", 0xAD),
    ]

    @Test(arguments: hidden) func validateRefusesAndDisplayShowsAToken(_ c: (String, UInt32)) throws {
        let s = String(try #require(Unicode.Scalar(c.1)))
        let cmd = "echo a" + s + "b"
        #expect(ApprovalRules.validate(tool: "Bash", command: cmd) == .containsInvisible, Comment(rawValue: c.0))
        let d = CommandDisplay.sanitize(cmd, flavour: .approve)
        let token = "⟦U+" + String(format: "%04X", c.1) + "⟧"
        #expect(d.text.contains(token) && d.hadHiddenCharacters && !d.text.unicodeScalars.contains(Unicode.Scalar(c.1)!), Comment(rawValue: c.0))
        #expect(throws: ApprovalRuleError.containsInvisible) { try WheelhouseStore(path: nil).addApprovalRule(command: cmd, id: "x", now: 1) }
    }

    @Test func plainSpaceAndVisibleNonASCIIStayCreatable() {
        #expect(ApprovalRules.validate(tool: "Bash", command: "echo  a b") == nil)
        #expect(ApprovalRules.validate(tool: "Bash", command: "echo caf\u{E9} \u{4E2D}\u{6587} 😀") == nil, "visible non-ASCII is allowed (the sheet warns)")
        #expect(ApprovalRules.validate(tool: "Bash", command: "echo \u{2800}") == .containsInvisible)
    }

    @Test func matchingIsStillByteExactForHiddenScalars() {
        // an existing (pre-hardening) rule row with a NBSP still matches only itself, byte for byte
        let r = [ApprovalRule(id: "r", pattern: "echo a\u{A0}b", createdAt: 1)]
        #expect(ApprovalRules.match(r, tool: "Bash", command: "echo a\u{A0}b") != nil)
        #expect(ApprovalRules.match(r, tool: "Bash", command: "echo a b") == nil)
        #expect(ApprovalRules.match(r, tool: "Bash", command: "echo a\u{2009}b") == nil)
    }

    @Test func sanitizeCwdTokensControlAndHiddenScalars() {
        #expect(CommandDisplay.sanitizeCwd("/Users/dev/code") == "/Users/dev/code")
        let s = CommandDisplay.sanitizeCwd("/a\u{202E}b\nc\u{7F}\u{A0}d")
        #expect(s == "/a⟦U+202E⟧b⟦U+000A⟧c⟦U+007F⟧⟦U+00A0⟧d")
        #expect(!s.contains("\n"))
    }
}

@Suite struct ApprovalPruneTests {
    func store() throws -> WheelhouseStore {
        let s = try WheelhouseStore(path: nil)
        try s.insert(Repo(id: "r1", name: "r", path: "/r", createdAt: 1))
        try s.insert(Project(id: "p1", repoId: "r1", name: "P", createdAt: 1, lastActiveAt: 1))
        try s.insert(Session(id: "s1", projectId: "p1", title: "T", cwd: "/x", startedAt: 1))
        return s
    }
    func ids(_ s: WheelhouseStore) throws -> [String] { try s.db.read { try String.fetchAll($0, sql: "SELECT id FROM pending_approvals ORDER BY id") } }

    @Test func prunesOnlyResolvedRowsOlderThanTheCutoff() throws {
        let s = try store()
        func add(_ id: String, resolved: Int?) throws {
            try s.insertPendingApproval(id: id, sessionId: "s1", tool: "Bash", command: "ls", cwd: nil, at: 1)
            if let resolved { try s.resolvePendingApproval(id: id, decision: .allow, at: resolved) }
        }
        try add("old", resolved: 100); try add("edge", resolved: 1000); try add("new", resolved: 2000); try add("open", resolved: nil)
        #expect(try s.pruneResolvedApprovals(before: 1000) == 1)
        #expect(try ids(s) == ["edge", "new", "open"], "strictly older than the cutoff; unresolved rows are never pruned")
        #expect(try s.pruneResolvedApprovals(before: 1000) == 0)
        #expect(try s.pruneResolvedApprovals(before: 10_000) == 2 && ids(s) == ["open"])
    }

    @Test func eachCallIsBoundedByLimit() throws {
        let s = try store()
        for i in 0..<25 {
            try s.insertPendingApproval(id: String(format: "a%02d", i), sessionId: "s1", tool: "Bash", command: "ls", cwd: nil, at: 1)
            try s.resolvePendingApproval(id: String(format: "a%02d", i), decision: .fallthrough, at: 5)
        }
        #expect(try s.pruneResolvedApprovals(before: 100, limit: 10) == 10)
        #expect(try ids(s).count == 15)
        #expect(try s.pruneResolvedApprovals(before: 100) == 15, "default limit (1000) clears the rest")
    }

    @Test func pruningShrinksDerivedRuleStatsButNeverTouchesRules() throws {
        let s = try store()
        try s.addApprovalRule(command: "ls", id: "r", now: 1)
        try s.insertPendingApproval(id: "a", sessionId: "s1", tool: "Bash", command: "ls", cwd: nil, at: 1)
        try s.resolvePendingApproval(id: "a", decision: .allow, at: 5)
        #expect(try s.approvalRules()[0].useCount == 1)
        try s.pruneResolvedApprovals(before: 100)
        let r = try s.approvalRules()
        #expect(r.count == 1 && r[0].useCount == 0 && r[0].lastUsedAt == nil)
    }
}
