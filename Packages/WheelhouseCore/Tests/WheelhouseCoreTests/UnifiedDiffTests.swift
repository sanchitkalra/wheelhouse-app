import Testing
import Foundation
@testable import WheelhouseCore

// docs/contracts/m6.md 5.2: UnifiedDiff.parse is pure. Diff text is built with explicit prefixes so that significant leading spaces are exact.
@Suite struct UnifiedDiffTests {
    static func parse(_ lines: [String], path: String = "/w/Foo.swift", base: String = "main") -> FileDiff {
        UnifiedDiff.parse(lines.joined(separator: "\n") + "\n", path: path, baseLabel: base)
    }
    static let header = ["diff --git a/Foo.swift b/Foo.swift", "index 1111111..2222222 100644", "--- a/Foo.swift", "+++ b/Foo.swift"]
    static func lines(_ h: DiffHunk) -> [(DiffLine.Kind, Int?, Int?, String)] { h.lines.map { ($0.k, $0.o, $0.n, $0.t) } }

    @Test func modifiedWithNumbering() throws {
        let d = Self.parse(Self.header + ["@@ -1,4 +1,5 @@", " import Foundation", "-let a = 1", "+let a = 2", "+let b = 3", " print(a)", " // end"])
        #expect(d.status == .modified && d.path == "/w/Foo.swift" && d.baseLabel == "main" && !d.binary && !d.truncated && d.oldPath == nil)
        let h = try #require(d.hunks.first)
        #expect(d.hunks.count == 1 && h.oldStart == 1 && h.newStart == 1 && h.header.hasPrefix("@@ -1,4 +1,5 @@"))
        let got = Self.lines(h)
        let want: [(DiffLine.Kind, Int?, Int?, String)] = [(.context, 1, 1, "import Foundation"), (.del, 2, nil, "let a = 1"), (.add, nil, 2, "let a = 2"),
                                                          (.add, nil, 3, "let b = 3"), (.context, 3, 4, "print(a)"), (.context, 4, 5, "// end")]
        #expect(got.count == want.count)
        for (g, w) in zip(got, want) { #expect(g.0 == w.0 && g.1 == w.1 && g.2 == w.2 && g.3 == w.3, "\(g) vs \(w)") }
    }
    @Test func multipleHunksKeepTheirOwnNumbers() throws {
        let d = Self.parse(Self.header + ["@@ -1,2 +1,2 @@", " a", "-b", "+B", "@@ -20,3 +21,3 @@ func tail() {", "     let x = 1", "-    return x", "+    return x + 1", " }"])
        #expect(d.hunks.count == 2)
        let h2 = d.hunks[1]
        #expect(h2.oldStart == 20 && h2.newStart == 21 && h2.header.hasPrefix("@@ -20,3 +21,3 @@") && h2.header.contains("func tail()"))
        let l = Self.lines(h2)
        #expect(l[0] == (.context, 20, 21, "    let x = 1") && l[1] == (.del, 21, nil, "    return x") && l[2] == (.add, nil, 22, "    return x + 1") && l[3] == (.context, 22, 23, "}"))
    }
    @Test func added() throws {
        let d = Self.parse(["diff --git a/new.txt b/new.txt", "new file mode 100644", "index 0000000..3333333", "--- /dev/null", "+++ b/new.txt", "@@ -0,0 +1 @@", "+hello"], path: "/w/new.txt")
        #expect(d.status == .added && d.path == "/w/new.txt" && d.oldPath == nil)
        let h = try #require(d.hunks.first)
        #expect(h.oldStart == 0 && h.newStart == 1)
        #expect(Self.lines(h).count == 1 && Self.lines(h)[0] == (.add, nil, 1, "hello"))
    }
    @Test func addedMultiLine() throws {
        let d = Self.parse(["diff --git a/n b/n", "new file mode 100644", "--- /dev/null", "+++ b/n", "@@ -0,0 +1,3 @@", "+a", "+b", "+c"])
        #expect(d.hunks.first?.lines.map(\.n) == [1, 2, 3] && d.hunks.first?.lines.allSatisfy { $0.o == nil && $0.k == .add } == true)
    }
    @Test func deleted() throws {
        let d = Self.parse(["diff --git a/old.txt b/old.txt", "deleted file mode 100644", "index 3333333..0000000", "--- a/old.txt", "+++ /dev/null", "@@ -1,2 +0,0 @@", "-one", "-two"], path: "/w/old.txt")
        #expect(d.status == .deleted)
        let h = try #require(d.hunks.first)
        #expect(h.newStart == 0 && h.oldStart == 1)
        #expect(Self.lines(h).map { $0.1 } == [1, 2] && Self.lines(h).allSatisfy { $0.0 == .del && $0.2 == nil })
    }
    @Test func rename() throws {
        let d = Self.parse(["diff --git a/old/name.txt b/new/name.txt", "similarity index 90%", "rename from old/name.txt", "rename to new/name.txt",
                            "index 4444444..5555555 100644", "--- a/old/name.txt", "+++ b/new/name.txt", "@@ -1,2 +1,2 @@", " keep", "-before", "+after"], path: "/w/new/name.txt")
        #expect(d.status == .renamed && d.oldPath == "old/name.txt")
        #expect(d.hunks.first?.lines.count == 3)
    }
    @Test func pureRenameWithoutHunks() {
        let d = Self.parse(["diff --git a/a.txt b/b.txt", "similarity index 100%", "rename from a.txt", "rename to b.txt"], path: "/w/b.txt")
        #expect(d.status == .renamed && d.oldPath == "a.txt" && d.hunks.isEmpty && !d.binary)
    }
    @Test func binary() {
        let d = Self.parse(["diff --git a/img.png b/img.png", "index 6666666..7777777 100644", "Binary files a/img.png and b/img.png differ"], path: "/w/img.png")
        #expect(d.binary && d.hunks.isEmpty && d.status == .modified)
        let newBin = Self.parse(["diff --git a/x.bin b/x.bin", "new file mode 100644", "index 0000000..8888888", "Binary files /dev/null and b/x.bin differ"], path: "/w/x.bin")
        #expect(newBin.binary && newBin.hunks.isEmpty && newBin.status == .added)
    }
    @Test func noNewlineMarkerIsMetaAndDoesNotShiftNumbers() throws {
        let d = Self.parse(Self.header + ["@@ -1 +1 @@", "-old", "\\ No newline at end of file", "+new", "\\ No newline at end of file"])
        let h = try #require(d.hunks.first)
        #expect(h.lines.count == 4)
        #expect(h.lines[0].k == .del && h.lines[0].o == 1 && h.lines[0].t == "old")
        #expect(h.lines[1].k == .meta && h.lines[1].o == nil && h.lines[1].n == nil && h.lines[1].t.contains("No newline at end of file"))
        #expect(h.lines[2].k == .add && h.lines[2].n == 1 && h.lines[2].t == "new")
        #expect(h.lines[3].k == .meta)
    }
    @Test func crlfLinesAreCountedByLineNotByGrapheme() throws {
        // Swift treats "\r\n" as ONE Character: splitting on "\n" Characters silently merges every line of a CRLF diff
        let text = ["diff --git a/w.txt b/w.txt", "--- a/w.txt", "+++ b/w.txt", "@@ -1,3 +1,3 @@", " one", "-two", "+TWO", " three"].joined(separator: "\r\n") + "\r\n"
        let d = UnifiedDiff.parse(text, path: "/w/w.txt", baseLabel: "main")
        let h = try #require(d.hunks.first)
        #expect(h.lines.count == 4, "got \(h.lines.map(\.t))")
        #expect(h.lines.map(\.k) == [.context, .del, .add, .context])
        #expect(h.lines.map { $0.t.trimmingCharacters(in: .controlCharacters) } == ["one", "two", "TWO", "three"])
        #expect(h.lines[3].o == 3 && h.lines[3].n == 3)
    }
    @Test func crlfInsideTheFileContent() throws {
        // a CRLF file: every content line carries a trailing \r that belongs to the file
        let d = UnifiedDiff.parse("diff --git a/f b/f\n--- a/f\n+++ b/f\n@@ -1,2 +1,2 @@\n a\r\n-b\r\n+c\r\n", path: "/w/f", baseLabel: "main")
        let h = try #require(d.hunks.first)
        #expect(h.lines.count == 3 && h.lines.map(\.k) == [.context, .del, .add])
        #expect(h.lines[1].t.hasPrefix("b") && h.lines[2].t.hasPrefix("c"))
    }
    @Test func tabsAndSpacesArePreserved() throws {
        let d = Self.parse(Self.header + ["@@ -1,2 +1,2 @@", "-\tindented with tab", "+\t\tdeeper  ", " \t mixed"])
        let l = try #require(d.hunks.first).lines
        #expect(l[0].t == "\tindented with tab" && l[1].t == "\t\tdeeper  " && l[2].t == "\t mixed", "\(l.map(\.t))")
    }
    @Test func contentThatLooksLikeHeadersIsStillContent() throws {
        // removing the SQL comment "-- note" is the diff line "--- note"; adding "++ x" is "+++ x"
        let d = Self.parse(Self.header + ["@@ -1,2 +1,2 @@", "--- note", "+++ x", " ctx"])
        let h = try #require(d.hunks.first)
        #expect(d.hunks.count == 1 && h.lines.count == 3, "\(h.lines)")
        #expect(h.lines[0].k == .del && h.lines[0].t == "-- note")
        #expect(h.lines[1].k == .add && h.lines[1].t == "++ x")
    }
    @Test func emptyContextLineWithTheSpaceStripped() throws {
        // some tools strip the single trailing space of an empty context line
        let d = Self.parse(Self.header + ["@@ -1,3 +1,3 @@", " a", "", "-b", "+c"])
        let l = try #require(d.hunks.first).lines
        #expect(l.count == 4 && l[1].k == .context && l[1].t.isEmpty && l[1].o == 2 && l[1].n == 2 && l[2].o == 3 && l[3].n == 3, "\(l)")
    }
    @Test func hunkHeaderForms() throws {
        for (hdr, os, ns) in [("@@ -1 +1 @@", 1, 1), ("@@ -0,0 +1,2 @@", 0, 1), ("@@ -5,0 +6,2 @@", 5, 6), ("@@ -10,3 +12 @@ func x()", 10, 12)] {
            let d = Self.parse(Self.header + [hdr, "+x"])
            let h = try #require(d.hunks.first, "\(hdr)")
            #expect(h.oldStart == os && h.newStart == ns, "\(hdr): \(h.oldStart) \(h.newStart)")
        }
    }
    @Test func emptyAndGarbageInput() {
        let e = UnifiedDiff.parse("", path: "/w/a", baseLabel: "main")
        #expect(e.status == .unchanged && e.hunks.isEmpty && !e.binary && e.path == "/w/a" && e.baseLabel == "main")
        for s in ["not a diff at all\n", "@@", "@@ -x +y @@\n+a\n", "+++ \n", String(repeating: "@@ -1 +1 @@\n", count: 500), "\u{0}\u{1}\u{2}"] {
            _ = UnifiedDiff.parse(s, path: "/w/a", baseLabel: "main")   // must not crash
        }
    }
    @Test func unicodeContentRoundTrips() throws {
        let d = Self.parse(Self.header + ["@@ -1 +1 @@", "-héllo", "+日本語 ✓ 🎉"])
        let l = try #require(d.hunks.first).lines
        #expect(l[0].t == "héllo" && l[1].t == "日本語 ✓ 🎉")
    }
    @Test func veryLongLineAndManyHunks() throws {
        let long = String(repeating: "x", count: 200_000)
        let d = Self.parse(Self.header + ["@@ -1 +1 @@", "-a", "+" + long])
        #expect(d.hunks.first?.lines[1].t.count == 200_000)
        var many = Self.header
        for i in 0..<2000 { many += ["@@ -\(i * 10 + 1) +\(i * 10 + 1) @@", "-a", "+b"] }
        #expect(Self.parse(many).hunks.count == 2000)
    }
    @Test func truncationFlagIsCarriedThroughCodable() throws {
        // `truncated` is set by the provider (2 MiB cap) and must survive the bridge: parse never invents it for a complete diff
        let complete = Self.parse(Self.header + ["@@ -1 +1 @@", "-a", "+b"])
        #expect(!complete.truncated)
        var t = complete; t.truncated = true
        let back = try JSONDecoder().decode(FileDiff.self, from: JSONEncoder().encode(t))
        #expect(back == t && back.truncated)
    }
    @Test func fixturesParse() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Tests/Fixtures/reader")
        let expect: [(String, FileDiff.Status, Int)] = [("diff-modified", .modified, 2), ("diff-added", .added, 1), ("diff-deleted", .deleted, 1), ("diff-rename", .renamed, 1), ("diff-no-newline", .modified, 1)]
        for (n, st, hunks) in expect {
            let text = try String(contentsOf: root.appendingPathComponent("\(n).patch"), encoding: .utf8)
            let d = UnifiedDiff.parse(text, path: "/w/\(n)", baseLabel: "main")
            #expect(d.status == st && d.hunks.count == hunks, "\(n): \(d.status) \(d.hunks.count)")
        }
        let b = UnifiedDiff.parse(try String(contentsOf: root.appendingPathComponent("diff-binary.patch"), encoding: .utf8), path: "/w/img.png", baseLabel: "main")
        #expect(b.binary)
    }
}
