import Testing
import Foundation
@testable import WheelhouseCore

/// Implementer A's checks of UnifiedDiff + GitDiffProvider (temp repos only).
struct GitDiffImplATests {
    @discardableResult func sh(_ dir: String, _ args: [String]) throws -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git"); p.arguments = ["-C", dir] + args
        p.environment = ["HOME": dir, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null", "PATH": "/usr/bin:/bin"]
        let o = Pipe(); p.standardOutput = o; p.standardError = Pipe(); try p.run(); p.waitUntilExit()
        return String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }
    func repo(branch: String = "main") throws -> String {
        let d = Self.real(NSTemporaryDirectory() + "wheelhouse-diff-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        try sh(d, ["init", "-q", "-b", branch])
        try sh(d, ["config", "user.email", "t@t"]); try sh(d, ["config", "user.name", "t"])
        try "one\ntwo\nthree\n".write(toFile: d + "/a.txt", atomically: true, encoding: .utf8)
        try sh(d, ["add", "."]); try sh(d, ["commit", "-q", "-m", "init"])
        return d
    }
    static func real(_ p: String) -> String { GitDiffProvider.real(p) }

    @Test func committedAndUncommittedAgainstMergeBase() async throws {
        let d = try repo()
        try sh(d, ["checkout", "-q", "-b", "feat"])
        try "one\nTWO\nthree\n".write(toFile: d + "/a.txt", atomically: true, encoding: .utf8)
        try sh(d, ["commit", "-q", "-am", "c"])
        try "one\nTWO\nthree\nfour\n".write(toFile: d + "/a.txt", atomically: true, encoding: .utf8)
        let diff = try await GitDiffProvider().diff(path: d + "/a.txt", worktree: d)
        #expect(diff.baseLabel == "main" && diff.status == .modified)
        let kinds = diff.hunks.flatMap(\.lines).map(\.k)
        #expect(kinds.filter { $0 == .add }.count == 2 && kinds.filter { $0 == .del }.count == 1)
        #expect(await GitDiffProvider().hasChanges(path: d + "/a.txt", worktree: d) == .changes(baseLabel: "main"))
    }
    @Test func untrackedDeletedOutsideAndNoDefaultBranch() async throws {
        let d = try repo(branch: "trunk")
        try "x\ny\n".write(toFile: d + "/new.txt", atomically: true, encoding: .utf8)
        let u = try await GitDiffProvider().diff(path: d + "/new.txt", worktree: d)
        #expect(u.status == .added && u.hunks.first?.lines.count == 2 && u.baseLabel == "HEAD")
        try FileManager.default.removeItem(atPath: d + "/a.txt")
        let del = try await GitDiffProvider().diff(path: d + "/a.txt", worktree: d)
        #expect(del.status == .deleted && del.hunks.first?.lines.allSatisfy { $0.k == .del } == true)
        await #expect(throws: DiffError.notInWorktree) { try await GitDiffProvider().diff(path: "/etc/hosts", worktree: d) }
        await #expect(throws: DiffError.notInWorktree) { try await GitDiffProvider().diff(path: d + "/ghost.txt", worktree: d) }
        #expect(await GitDiffProvider().hasChanges(path: d + "/a.txt", worktree: d) == .changes(baseLabel: "HEAD"))
    }
    @Test func notARepoAndBinary() async throws {
        let plain = Self.real(NSTemporaryDirectory() + "wheelhouse-plain-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(atPath: plain, withIntermediateDirectories: true)
        try "x".write(toFile: plain + "/f", atomically: true, encoding: .utf8)
        await #expect(throws: DiffError.notARepo) { try await GitDiffProvider().diff(path: plain + "/f", worktree: plain) }
        let d = try repo()
        try Data([0, 1, 2, 0, 255]).write(to: URL(fileURLWithPath: d + "/b.bin"))
        let bin = try await GitDiffProvider().diff(path: d + "/b.bin", worktree: d)
        #expect(bin.binary && bin.hunks.isEmpty)
    }
    @Test func repoConfiguredProgramsNeverRun() async throws {
        let d = try repo()
        let marker = d + "-marker"
        let script = d + "-prog.sh"
        try "#!/bin/sh\ntouch \(marker)\ncat \"$@\"\n".write(toFile: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script)
        try sh(d, ["config", "diff.external", script]); try sh(d, ["config", "diff.evil.textconv", script])
        try sh(d, ["config", "filter.evil.clean", script]); try sh(d, ["config", "filter.evil.smudge", script])
        try sh(d, ["config", "core.fsmonitor", script])
        try "*.txt diff=evil filter=evil\n".write(toFile: d + "/.gitattributes", atomically: true, encoding: .utf8)
        try "one\nCHANGED\nthree\n".write(toFile: d + "/a.txt", atomically: true, encoding: .utf8)
        _ = try? await GitDiffProvider().diff(path: d + "/a.txt", worktree: d)
        let again = try await GitDiffProvider().diff(path: d + "/a.txt", worktree: d)
        #expect(!again.hunks.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: marker), "a repo-supplied program ran")
    }
    @Test func indexLockHeldStillWorks() async throws {
        let d = try repo()
        try "".write(toFile: d + "/.git/index.lock", atomically: true, encoding: .utf8)
        try "one\nchanged\nthree\n".write(toFile: d + "/a.txt", atomically: true, encoding: .utf8)
        let diff = try await GitDiffProvider().diff(path: d + "/a.txt", worktree: d)
        #expect(!diff.hunks.isEmpty)
    }

    // MARK: parser
    @Test func parsesHunksNumbersAndMeta() {
        let t = "diff --git a/f b/f\nindex 1..2 100644\n--- a/f\n+++ b/f\n@@ -1,3 +1,3 @@ fn\n a\n-b\n+B\n c\n\\ No newline at end of file\n@@ -10 +10,2 @@\n x\r\n+\ty\r\n"
        let d = UnifiedDiff.parse(t, path: "f", baseLabel: "main")
        #expect(d.status == .modified && d.hunks.count == 2 && !d.truncated)
        let h = d.hunks[0]
        #expect(h.oldStart == 1 && h.newStart == 1 && h.lines.map(\.k) == [.context, .del, .add, .context, .meta])
        #expect(h.lines[1].o == 2 && h.lines[1].n == nil && h.lines[2].n == 2 && h.lines[3].o == 3 && h.lines[3].n == 3)
        #expect(d.hunks[1].lines.map(\.t) == ["x", "\ty"])
    }
    @Test func parsesAddedDeletedRenamedBinaryTruncated() {
        let add = UnifiedDiff.parse("diff --git a/n b/n\nnew file mode 100644\n--- /dev/null\n+++ b/n\n@@ -0,0 +1 @@\n+hi\n", path: "n", baseLabel: "HEAD")
        #expect(add.status == .added && add.hunks[0].oldStart == 0 && add.hunks[0].lines == [DiffLine(k: .add, n: 1, t: "hi")])
        let del = UnifiedDiff.parse("diff --git a/n b/n\ndeleted file mode 100644\n--- a/n\n+++ /dev/null\n@@ -1 +0,0 @@\n-hi\n", path: "n", baseLabel: "x")
        #expect(del.status == .deleted)
        let ren = UnifiedDiff.parse("diff --git a/o b/n\nsimilarity index 90%\nrename from o\nrename to n\n", path: "n", baseLabel: "x")
        #expect(ren.status == .renamed && ren.oldPath == "o")
        #expect(UnifiedDiff.parse("diff --git a/b b/b\nBinary files a/b and b/b differ\n", path: "b", baseLabel: "x").binary)
        #expect(UnifiedDiff.parse("@@ -1,5 +1,5 @@\n a\n b\n", path: "p", baseLabel: "x").truncated)
        #expect(UnifiedDiff.parse("", path: "p", baseLabel: "x").status == .unchanged)
    }
}
