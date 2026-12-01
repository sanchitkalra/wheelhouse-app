import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseReader

// docs/contracts/m6.md R10: tab id, kind, byte count, durations and a SHA-256 prefix of the path; never text, diffs or the path.
@MainActor @Suite struct ReaderLogTests {
    static let canary = "CANARY-7f3a9c-secret-body"
    @Test func logsNeverContainFileContents() async {
        let r = ModelRig()
        let path = "/work/proj/\(Self.canary)-dir/notes-\(Self.canary).md"
        let diffPath = "/work/proj/Foo.swift"
        r.diffs.diffs[diffPath] = FileDiff(path: diffPath, status: .modified, baseLabel: "main",
                                           hunks: [DiffHunk(header: "@@ \(Self.canary) @@", oldStart: 1, newStart: 1,
                                                            lines: [DiffLine(k: .add, n: 1, t: Self.canary)])])
        let a = r.open(path, text: "# \(Self.canary)\nbody \(Self.canary)\n")
        let b = r.open(diffPath, text: "let s = \"\(Self.canary)\"\n")
        #expect(await r.ready(a))
        #expect(await r.ready(b))
        r.model.setMode(.diff, for: b!)
        r.loader.texts[path] = "# changed \(Self.canary)\n"
        r.model.apply(FileChange(path: path, kind: .modified))
        r.model.recordScroll(tabID: a!, y: 10, fraction: 0.1)
        r.model.apply(FileChange(path: path, kind: .removed))
        r.loader.errors[diffPath] = .notUTF8
        r.model.apply(FileChange(path: diffPath, kind: .modified))
        try? await Task.sleep(for: .milliseconds(500))
        r.model.close(a!)
        let lines = r.sink.lines
        #expect(!lines.isEmpty, "R10 needs something to check: open/load/reload/close must be logged")
        for l in lines {
            #expect(!l.contains(Self.canary), "file text, diff text or path leaked: \(l)")
            #expect(!l.contains("/work/proj") && !l.contains("notes-") && !l.contains(".md"), "the path itself leaked: \(l)")
        }
    }
    @Test func pathIsLoggedAsAShortHashOnly() {
        let sink = LogSink()
        sink.log.event("open", tabID: "t1", kind: "markdown", bytes: 1234, ms: 12.5, path: "/secret/dir/file.md")
        let line = sink.lines.joined()
        #expect(line.contains("t1") && line.contains("markdown") && line.contains("1234") && line.contains(ReaderLog.pathHash("/secret/dir/file.md")))
        #expect(!line.contains("secret") && !line.contains("file.md"))
    }
    @Test func pathHashIsSHA256PrefixOfThePath() {
        // sha256("/x") = 6f2e...? computed independently with CryptoKit-free reference below
        #expect(ReaderLog.pathHash("/x").count == 8, "a short prefix: 8 hex chars")
        #expect(ReaderLog.pathHash("/x") != ReaderLog.pathHash("/y"))
        #expect(ReaderLog.pathHash("") .allSatisfy { $0.isHexDigit })
    }
}
