import Testing
import Foundation
@testable import WheelhouseCore

// docs/contracts/m6.md 5.2: GitDiffProvider against temp repos only. No network, no real agent, never the user's repos or global git config.
// Env isolation: GIT_CONFIG_GLOBAL/SYSTEM = /dev/null so the developer's config cannot change results either way.

final class DiffTempRepo: @unchecked Sendable {
    let dir: URL
    let marker: URL
    static let gitPath: String? = ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"].first { FileManager.default.isExecutableFile(atPath: $0) }
    init(branch: String = "main") throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("wheelhouse-gitdiff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        dir = base.resolvingSymlinksInPath().appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        marker = base.resolvingSymlinksInPath().appendingPathComponent("MARKER-hostile-program-ran")
        try git("init", "-q", "-b", branch)
        try git("config", "user.name", "T"); try git("config", "user.email", "t@example.com"); try git("config", "commit.gpgsign", "false")
    }
    deinit { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
    var path: String { dir.path }
    func file(_ name: String) -> String { dir.appendingPathComponent(name).path }
    func write(_ name: String, _ text: String) throws {
        let u = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: u, atomically: true, encoding: .utf8)
    }
    @discardableResult func git(_ args: String..., cwd: URL? = nil) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Self.gitPath ?? "/usr/bin/git")
        p.arguments = args
        p.currentDirectoryURL = cwd ?? dir
        p.environment = ["PATH": "/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin", "HOME": dir.deletingLastPathComponent().path, "GIT_CONFIG_GLOBAL": "/dev/null",
                         "GIT_CONFIG_SYSTEM": "/dev/null", "GIT_AUTHOR_DATE": "2020-01-01T00:00:00Z", "GIT_COMMITTER_DATE": "2020-01-01T00:00:00Z", "LC_ALL": "C"]
        let out = Pipe(), err = Pipe(); p.standardOutput = out; p.standardError = err
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile(); _ = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw NSError(domain: "git", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: args.joined(separator: " ")]) }
        return String(decoding: data, as: UTF8.self)
    }
    func commit(_ msg: String = "c") throws { try git("add", "-A"); try git("commit", "-q", "-m", msg) }
    var markerRan: Bool { FileManager.default.fileExists(atPath: marker.path) }
    /// An executable script that records that it ran. Never invoked by the tests themselves.
    func hostileScript() throws -> String {
        let s = dir.deletingLastPathComponent().appendingPathComponent("hostile.sh")
        try "#!/bin/sh\ntouch '\(marker.path)'\ncat \"$1\" 2>/dev/null\nexit 0\n".write(to: s, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: s.path)
        return s.path
    }
}

extension Trait where Self == ConditionTrait { static var needsGit: Self { .enabled(if: DiffTempRepo.gitPath != nil, "git is not installed") } }

@Suite(.serialized, .needsGit) struct GitDiffProviderTests {
    let p = GitDiffProvider()
    static func adds(_ d: FileDiff) -> [String] { d.hunks.flatMap(\.lines).filter { $0.k == .add }.map(\.t) }
    static func dels(_ d: FileDiff) -> [String] { d.hunks.flatMap(\.lines).filter { $0.k == .del }.map(\.t) }

    @Test func committedAndUncommittedAgainstMergeBase() async throws {
        let r = try DiffTempRepo()
        try r.write("f.txt", "1\n2\n3\n4\n5\n6\n7\n8\n9\n"); try r.commit("base")
        try r.git("checkout", "-q", "-b", "feature")
        try r.write("f.txt", "1\ntwo\n3\n4\n5\n6\n7\n8\n9\n"); try r.commit("committed change")
        try r.write("f.txt", "1\ntwo\n3\n4\n5\n6\n7\n8\nnine\n")   // uncommitted
        let d = try await p.diff(path: r.file("f.txt"), worktree: r.path)
        #expect(d.baseLabel == "main" && d.status == .modified && !d.binary && !d.truncated && d.path == r.file("f.txt"))
        #expect(Self.adds(d) == ["two", "nine"] && Self.dels(d) == ["2", "9"], "everything the project changed, committed or not: adds \(Self.adds(d)) dels \(Self.dels(d))")
        #expect(await p.hasChanges(path: r.file("f.txt"), worktree: r.path) == .changes(baseLabel: "main"))
    }
    @Test func baseIsMergeBaseNotTheMovedBranchTip() async throws {
        let r = try DiffTempRepo()
        try r.write("f.txt", "a\nb\nc\n"); try r.commit("base")
        try r.git("checkout", "-q", "-b", "feature")
        try r.write("f.txt", "a\nB\nc\n"); try r.commit("feature change")
        try r.git("checkout", "-q", "main")
        try r.write("other.txt", "unrelated\n"); try r.write("f.txt", "a\nb\nc\nmain-only\n"); try r.commit("main moved on")
        try r.git("checkout", "-q", "feature")
        let d = try await p.diff(path: r.file("f.txt"), worktree: r.path)
        #expect(Self.adds(d) == ["B"] && Self.dels(d) == ["b"], "main's later commit must not show as a reverse change: \(Self.adds(d)) \(Self.dels(d))")
    }
    @Test func untrackedFileIsAllAdded() async throws {
        let r = try DiffTempRepo()
        try r.write("base.txt", "x\n"); try r.commit()
        try r.write("new.txt", "l1\nl2\nl3\n")
        let d = try await p.diff(path: r.file("new.txt"), worktree: r.path)
        #expect(d.status == .added && d.oldPath == nil && Self.adds(d) == ["l1", "l2", "l3"] && Self.dels(d).isEmpty)
        #expect(d.hunks.flatMap(\.lines).compactMap(\.n) == [1, 2, 3])
        #expect(await p.hasChanges(path: r.file("new.txt"), worktree: r.path) == .changes(baseLabel: d.baseLabel))
    }
    @Test func deletedFile() async throws {
        let r = try DiffTempRepo()
        try r.write("gone.txt", "one\ntwo\n"); try r.write("keep.txt", "k\n"); try r.commit()
        try FileManager.default.removeItem(atPath: r.file("gone.txt"))
        let d = try await p.diff(path: r.file("gone.txt"), worktree: r.path)
        #expect(d.status == .deleted && Self.dels(d) == ["one", "two"] && Self.adds(d).isEmpty)
    }
    @Test func unchangedTrackedFile() async throws {
        let r = try DiffTempRepo()
        try r.write("f.txt", "same\n"); try r.commit()
        let d = try await p.diff(path: r.file("f.txt"), worktree: r.path)
        #expect(d.status == .unchanged && d.hunks.isEmpty)
        #expect(await p.hasChanges(path: r.file("f.txt"), worktree: r.path) == .none)
    }
    @Test func fileOutsideWorktreeIsNotInWorktree() async throws {
        let r = try DiffTempRepo(), other = try DiffTempRepo()
        try r.write("f.txt", "x\n"); try r.commit()
        try other.write("o.txt", "y\n"); try other.commit()
        try other.write("o.txt", "z\n")
        await #expect(throws: DiffError.notInWorktree) { try await p.diff(path: other.file("o.txt"), worktree: r.path) }
        await #expect(throws: DiffError.notInWorktree) { try await p.diff(path: "/etc/hosts", worktree: r.path) }
        await #expect(throws: DiffError.notInWorktree) { try await p.diff(path: r.path + "/../" + other.dir.lastPathComponent + "/o.txt", worktree: r.path) }
        await #expect(throws: DiffError.notInWorktree) { try await p.diff(path: r.path + "-sibling/f.txt", worktree: r.path) }   // prefix match is not containment
        #expect(await p.hasChanges(path: other.file("o.txt"), worktree: r.path) == .none)
    }
    @Test func symlinkPointingOutsideIsNotInWorktree() async throws {
        let r = try DiffTempRepo(), other = try DiffTempRepo()
        try other.write("secret.txt", "s\n")
        try FileManager.default.createSymbolicLink(atPath: r.file("link.txt"), withDestinationPath: other.file("secret.txt"))
        try r.write("f.txt", "x\n"); try r.commit()
        await #expect(throws: DiffError.notInWorktree) { try await p.diff(path: r.file("link.txt"), worktree: r.path) }
        await #expect(throws: DiffError.notInWorktree) { try await p.diff(path: other.file("secret.txt"), worktree: r.path) }
    }
    @Test func ignoredFileIsNotInWorktree() async throws {
        let r = try DiffTempRepo()
        try r.write(".gitignore", "secret.log\n"); try r.write("f.txt", "x\n"); try r.commit()
        try r.write("secret.log", "ignored\n")
        await #expect(throws: DiffError.notInWorktree) { try await p.diff(path: r.file("secret.log"), worktree: r.path) }
    }
    @Test func notARepo() async throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("wheelhouse-norepo-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: d) }
        try "x".write(to: d.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        await #expect(throws: DiffError.notARepo) { try await p.diff(path: d.appendingPathComponent("a.txt").path, worktree: d.path) }
        #expect(await p.hasChanges(path: d.appendingPathComponent("a.txt").path, worktree: d.path) == .none)
        await #expect(throws: (any Error).self) { try await p.diff(path: "/nope/a.txt", worktree: "/nope") }
    }
    @Test func noRemoteAndNoMainFallsBackToHEAD() async throws {
        let r = try DiffTempRepo(branch: "trunk")
        try r.write("f.txt", "a\nb\n"); try r.commit("first")
        try r.write("f.txt", "a\nb\nc\n"); try r.commit("second, committed: must NOT appear with a HEAD base")
        try r.write("f.txt", "a\nb\nc\nd\n")
        let d = try await p.diff(path: r.file("f.txt"), worktree: r.path)
        #expect(d.baseLabel == "HEAD", "label HEAD, got \(d.baseLabel)")
        #expect(Self.adds(d) == ["d"] && Self.dels(d).isEmpty, "uncommitted only: \(Self.adds(d))")
    }
    @Test func masterIsTheSecondChoice() async throws {
        let r = try DiffTempRepo(branch: "master")
        try r.write("f.txt", "a\n"); try r.commit()
        try r.git("checkout", "-q", "-b", "work")
        try r.write("f.txt", "a\nb\n"); try r.commit()
        let d = try await p.diff(path: r.file("f.txt"), worktree: r.path)
        #expect(d.baseLabel == "master" && Self.adds(d) == ["b"])
    }
    @Test func originHeadIsPreferredOverLocalMain() async throws {
        let r = try DiffTempRepo()
        try r.write("f.txt", "a\n"); try r.commit("base")
        let remote = r.dir.deletingLastPathComponent().appendingPathComponent("remote.git")
        try r.git("clone", "-q", "--bare", r.path, remote.path, cwd: r.dir.deletingLastPathComponent())
        try r.git("remote", "add", "origin", remote.path)
        try r.git("fetch", "-q", "origin")
        try r.git("remote", "set-head", "origin", "main")
        try r.git("checkout", "-q", "-b", "work")
        try r.write("f.txt", "a\nb\n"); try r.commit("work")
        // local main now drifts ahead; origin/main stays at base
        try r.git("checkout", "-q", "main"); try r.write("m.txt", "m\n"); try r.commit("local main only"); try r.git("checkout", "-q", "work")
        let d = try await p.diff(path: r.file("f.txt"), worktree: r.path)
        #expect(d.baseLabel.contains("main") && Self.adds(d) == ["b"], "label \(d.baseLabel)")
    }
    @Test func renamedFileShowsAsAddedBecauseRenamesAreOff() async throws {
        let r = try DiffTempRepo()
        try r.write("old.txt", "keep1\nkeep2\nkeep3\n"); try r.commit()
        try r.git("mv", "old.txt", "new.txt")
        let d = try await p.diff(path: r.file("new.txt"), worktree: r.path)
        #expect(d.status == .added && Self.adds(d) == ["keep1", "keep2", "keep3"], "--no-renames: \(d.status)")
    }
    @Test func binaryFileReportsBinaryWithNoHunks() async throws {
        let r = try DiffTempRepo()
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0x02]).write(to: r.dir.appendingPathComponent("a.bin"))
        try r.commit()
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x09, 0x08, 0x07]).write(to: r.dir.appendingPathComponent("a.bin"))
        let d = try await p.diff(path: r.file("a.bin"), worktree: r.path)
        #expect(d.binary && d.hunks.isEmpty)
    }
    @Test func unicodeAndSpacedFileNames() async throws {
        let r = try DiffTempRepo()
        try r.write("日本 語/ファイル name.txt", "a\n"); try r.commit()
        try r.write("日本 語/ファイル name.txt", "a\nb\n")
        let d = try await p.diff(path: r.file("日本 語/ファイル name.txt"), worktree: r.path)
        #expect(d.status == .modified && Self.adds(d) == ["b"], "core.quotepath=false and the pathspec after --")
    }
    @Test func worktreePathNeedNotBeCanonical() async throws {
        // /var -> /private/var on macOS: the DB may hold either form; the file path handed in is canonical
        let r = try DiffTempRepo()
        try r.write("f.txt", "a\n"); try r.commit(); try r.write("f.txt", "a\nb\n")
        let nonCanonical = r.path.hasPrefix("/private") ? String(r.path.dropFirst("/private".count)) : r.path
        let d = try await p.diff(path: r.file("f.txt"), worktree: nonCanonical)
        #expect(Self.adds(d) == ["b"])
    }
    @Test func fileNamedLikeAnOptionIsNotParsedAsAFlag() async throws {
        let r = try DiffTempRepo()
        try r.write("-p", "x\n"); try r.write("ok.txt", "y\n"); try r.commit(); try r.write("-p", "x\nz\n")
        let d = try await p.diff(path: r.file("-p"), worktree: r.path)
        #expect(Self.adds(d) == ["z"], "`--` before the pathspec")
    }

    // MARK: safety. Viewing a diff must not run repo-supplied commands.
    @Test func repoConfigDiffToolsAreNotExecuted() async throws {
        let r = try DiffTempRepo()
        let script = try r.hostileScript()
        try r.write("a.txt", "one\n"); try r.write("b.txt", "one\n"); try r.commit()
        try r.git("config", "diff.external", script)
        try r.git("config", "diff.evil.textconv", script)
        try r.git("config", "diff.evil.cachetextconv", "false")
        try r.write(".gitattributes", "*.txt diff=evil\n")
        try r.write("a.txt", "one\ntwo\n")
        try r.write("untracked.txt", "fresh\n")
        let d = try await p.diff(path: r.file("a.txt"), worktree: r.path)
        #expect(!r.markerRan, "diff.external / textconv ran for a tracked file")
        #expect(Self.adds(d) == ["two"], "the real change is still shown, not the hostile program's output: \(Self.adds(d))")
        _ = await p.hasChanges(path: r.file("a.txt"), worktree: r.path)
        #expect(!r.markerRan, "hasChanges ran a repo-supplied command")
        let u = try await p.diff(path: r.file("untracked.txt"), worktree: r.path)
        #expect(!r.markerRan, "an untracked file (--no-index) ran a repo-supplied command")
        #expect(Self.adds(u) == ["fresh"])
    }
    @Test func environmentExternalDiffAndOptsAreIgnored() async throws {
        let r = try DiffTempRepo()
        let script = try r.hostileScript()
        try r.write("f.txt", (1...30).map { "line \($0)" }.joined(separator: "\n") + "\n"); try r.commit()
        try r.write("f.txt", (1...30).map { $0 == 15 ? "CHANGED" : "line \($0)" }.joined(separator: "\n") + "\n")
        setenv("GIT_EXTERNAL_DIFF", script, 1); setenv("GIT_DIFF_OPTS", "--unified=99", 1)
        defer { unsetenv("GIT_EXTERNAL_DIFF"); unsetenv("GIT_DIFF_OPTS") }
        let d = try await p.diff(path: r.file("f.txt"), worktree: r.path)
        #expect(!r.markerRan, "GIT_EXTERNAL_DIFF from the app's environment must be unset")
        let ctx = d.hunks.flatMap(\.lines).filter { $0.k == .context }.count
        #expect(ctx == 6, "-U3 means 3 lines of context each side; GIT_DIFF_OPTS must be unset (got \(ctx))")
    }
    @Test func repoColorAndPrefixConfigDoesNotCorruptParsing() async throws {
        let r = try DiffTempRepo()
        try r.write("f.txt", "a\nb\n"); try r.commit()
        try r.git("config", "color.ui", "always"); try r.git("config", "color.diff", "always")
        try r.git("config", "diff.noprefix", "true"); try r.git("config", "diff.mnemonicPrefix", "true")
        try r.git("config", "diff.renames", "copies"); try r.git("config", "diff.context", "9")
        try r.write("f.txt", "a\nB\n")
        let d = try await p.diff(path: r.file("f.txt"), worktree: r.path)
        #expect(Self.adds(d) == ["B"] && Self.dels(d) == ["b"] && d.status == .modified, "--no-color, -U3, --no-renames are explicit")
        #expect(!d.hunks.flatMap(\.lines).contains { $0.t.contains("\u{1B}") })
    }
    @Test func repoFsmonitorHookIsNotExecuted() async throws {
        // Beyond the two flags the contract names: core.fsmonitor is also a repo-supplied command run by `git diff`. (Hardening gap if it fails.)
        let r = try DiffTempRepo()
        let script = try r.hostileScript()
        try r.write("f.txt", "a\n"); try r.commit(); try r.write("f.txt", "a\nb\n")
        try r.git("config", "core.fsmonitor", script)
        _ = try? await p.diff(path: r.file("f.txt"), worktree: r.path)
        #expect(!r.markerRan, "core.fsmonitor from repo config ran during diff")
    }
    @Test func usesNoOptionalLocks() async throws {
        let r = try DiffTempRepo()
        try r.write("f.txt", "a\n"); try r.write("g.txt", "g\n"); try r.commit()
        // stale stat info: git would normally refresh (rewrite) the index while diffing
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-500)], ofItemAtPath: r.file("g.txt"))
        try r.write("f.txt", "a\nb\n")
        let index = r.dir.appendingPathComponent(".git/index")
        let before = try Data(contentsOf: index)
        // the agent holds the index lock
        let lock = r.dir.appendingPathComponent(".git/index.lock")
        try "agent".write(to: lock, atomically: false, encoding: .utf8)
        let d = try await p.diff(path: r.file("f.txt"), worktree: r.path)
        #expect(Self.adds(d) == ["b"], "the diff still succeeds with the index locked")
        _ = await p.hasChanges(path: r.file("f.txt"), worktree: r.path)
        #expect(try String(contentsOf: lock, encoding: .utf8) == "agent", "the agent's lock file is untouched")
        try FileManager.default.removeItem(at: lock)
        let d2 = try await p.diff(path: r.file("f.txt"), worktree: r.path)
        #expect(Self.adds(d2) == ["b"])
        #expect(try Data(contentsOf: index) == before, "GIT_OPTIONAL_LOCKS=0: the diff never rewrites the index")
    }
    @Test func outputIsCappedAtTwoMiB() async throws {
        let r = try DiffTempRepo()
        let old = (0..<60_000).map { "old line number \($0) padding padding padding" }.joined(separator: "\n") + "\n"
        try r.write("big.txt", old); try r.commit()
        try r.write("big.txt", (0..<60_000).map { "new line number \($0) padding padding padding" }.joined(separator: "\n") + "\n")
        let start = Date()
        let d = try await p.diff(path: r.file("big.txt"), worktree: r.path)
        #expect(d.truncated, "the change is ~6 MiB of diff")
        let bytes = d.hunks.flatMap(\.lines).reduce(0) { $0 + $1.t.utf8.count }
        #expect(bytes <= 2 * 1024 * 1024, "kept \(bytes) bytes of text")
        #expect(bytes > 1_000_000, "but it keeps most of the budget, not nothing: \(bytes)")
        #expect(Date().timeIntervalSince(start) < 5, "capped output must not wait for the whole diff")
    }
    @Test func smallDiffIsNotMarkedTruncated() async throws {
        let r = try DiffTempRepo()
        try r.write("f.txt", "a\n"); try r.commit(); try r.write("f.txt", "b\n")
        #expect(try await p.diff(path: r.file("f.txt"), worktree: r.path).truncated == false)
    }
    @Test func concurrentDiffsDoNotInterfere() async throws {
        let r = try DiffTempRepo()
        for i in 0..<6 { try r.write("f\(i).txt", "base\(i)\n") }
        try r.commit()
        for i in 0..<6 { try r.write("f\(i).txt", "base\(i)\nadded\(i)\n") }
        let prov = p, root = r.path, files = (0..<6).map { r.file("f\($0).txt") }
        let results = try await withThrowingTaskGroup(of: (Int, [String]).self) { g in
            for i in 0..<6 { g.addTask { let d = try await prov.diff(path: files[i], worktree: root); return (i, d.hunks.flatMap(\.lines).filter { $0.k == .add }.map(\.t)) } }
            return try await g.reduce(into: [Int: [String]]()) { $0[$1.0] = $1.1 }
        }
        for i in 0..<6 { #expect(results[i] == ["added\(i)"]) }
    }
}
