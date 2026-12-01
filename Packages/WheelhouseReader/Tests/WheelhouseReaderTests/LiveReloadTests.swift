import Testing
import Foundation
@testable import WheelhouseReader

// docs/contracts/m6.md 5.1 / 4.5: FSEventsWatcher on a real temp directory (no network, no agent). The p95 here is
// file write -> FileChange; the "<= 300 ms to pixels" budget also needs the model debounce (80/200 ms) and the render, measured in the web tests.
final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var _items: [(FileChange, Date)] = []
    func add(_ c: FileChange) { lock.lock(); _items.append((c, Date())); lock.unlock() }
    var items: [(FileChange, Date)] { lock.lock(); defer { lock.unlock() }; return _items }
    func changes(for path: String) -> [(FileChange, Date)] { items.filter { $0.0.path == path } }
}

@Suite(.serialized) struct LiveReloadTests {
    /// A canonical (symlink-free) temp dir: /var -> /private/var on macOS, and the watcher filters on canonical paths.
    static func tempDir() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("wheelhouse-live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u.resolvingSymlinksInPath()
    }
    static func start(_ w: FSEventsWatcher, into c: Collected) -> Task<Void, Never> { Task { for await ch in w.changes { c.add(ch) } } }
    static func waitFor(_ s: Double = 3, _ cond: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if cond() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
        return cond()
    }
    static func settleStream() async { try? await Task.sleep(for: .milliseconds(300)) }   // FSEvents needs a moment to arm

    @Test func overwriteIsReportedAsModified() async throws {
        let dir = try Self.tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("a.md"); try "one".write(to: f, atomically: false, encoding: .utf8)
        let w = FSEventsWatcher(), got = Collected(); let t = Self.start(w, into: got); defer { t.cancel() }
        w.watch([f.path]); await Self.settleStream()
        try "two".write(to: f, atomically: false, encoding: .utf8)
        #expect(await Self.waitFor { got.changes(for: f.path).contains { $0.0.kind == .modified } }, "\(got.items.map(\.0))")
    }
    @Test func twentyOverwritesAreEachSeenWithP95Under300ms() async throws {
        let dir = try Self.tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("live.md"); try "0".write(to: f, atomically: false, encoding: .utf8)
        let w = FSEventsWatcher(), got = Collected(); let t = Self.start(w, into: got); defer { t.cancel() }
        w.watch([f.path]); await Self.settleStream()
        var latencies: [Double] = []
        for i in 1...20 {
            let before = got.changes(for: f.path).count
            let wrote = Date()
            try "v\(i)".write(to: f, atomically: false, encoding: .utf8)
            let seen = await Self.waitFor(2) { got.changes(for: f.path).count > before }
            #expect(seen, "write \(i) was never reported")
            if seen { latencies.append(got.changes(for: f.path)[before].1.timeIntervalSince(wrote) * 1000) }
            try await Task.sleep(for: .milliseconds(120))   // a quiet gap so each write is its own event
        }
        let sorted = latencies.sorted()
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        #expect(sorted.count == 20)
        #expect(p95 < 300, "p95 \(p95) ms of \(sorted.map { Int($0) })")
    }
    @Test func atomicSaveIsSeenAsModified() async throws {
        let dir = try Self.tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("doc.md"); try "one".write(to: f, atomically: false, encoding: .utf8)
        let w = FSEventsWatcher(), got = Collected(); let t = Self.start(w, into: got); defer { t.cancel() }
        w.watch([f.path]); await Self.settleStream()
        // write temp + rename over (what editors and agents do): removed+created within 200 ms are reported as modified
        let tmp = dir.appendingPathComponent(".doc.md.tmp")
        try "two".write(to: tmp, atomically: false, encoding: .utf8)
        _ = try FileManager.default.replaceItemAt(f, withItemAt: tmp)
        #expect(await Self.waitFor { got.changes(for: f.path).contains { $0.0.kind == .modified } }, "\(got.items.map(\.0))")
        try await Task.sleep(for: .milliseconds(400))
        #expect(!got.changes(for: f.path).contains { $0.0.kind == .removed }, "rename-over must not look like a deletion: \(got.items.map(\.0))")
        #expect(got.changes(for: tmp.path).isEmpty, "the temp file is not in the watched set")
    }
    @Test func deleteThenRecreate() async throws {
        let dir = try Self.tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let f = dir.appendingPathComponent("gone.md"); try "one".write(to: f, atomically: false, encoding: .utf8)
        let w = FSEventsWatcher(), got = Collected(); let t = Self.start(w, into: got); defer { t.cancel() }
        w.watch([f.path]); await Self.settleStream()
        try FileManager.default.removeItem(at: f)
        #expect(await Self.waitFor { got.changes(for: f.path).contains { $0.0.kind == .removed } }, "\(got.items.map(\.0))")
        try await Task.sleep(for: .milliseconds(500))   // well past the 200 ms rename-over window
        let n = got.changes(for: f.path).count
        try "back".write(to: f, atomically: false, encoding: .utf8)
        #expect(await Self.waitFor { got.changes(for: f.path).count > n && got.changes(for: f.path).last.map { $0.0.kind != .removed } == true },
                "created (or modified) after recreate: \(got.items.map(\.0))")
    }
    @Test func onlyWatchedPathsAreReported() async throws {
        let dir = try Self.tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.md"), b = dir.appendingPathComponent("b.md")
        try "a".write(to: a, atomically: false, encoding: .utf8); try "b".write(to: b, atomically: false, encoding: .utf8)
        let w = FSEventsWatcher(), got = Collected(); let t = Self.start(w, into: got); defer { t.cancel() }
        w.watch([a.path]); await Self.settleStream()
        try "b2".write(to: b, atomically: false, encoding: .utf8)
        try "a2".write(to: a, atomically: false, encoding: .utf8)
        #expect(await Self.waitFor { !got.changes(for: a.path).isEmpty })
        try await Task.sleep(for: .milliseconds(300))
        #expect(got.changes(for: b.path).isEmpty, "a sibling in the same directory is filtered out")
        #expect(got.items.allSatisfy { $0.0.path == a.path })
    }
    @Test func watchReplacesTheSetAndIsIdempotent() async throws {
        let dir = try Self.tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.md"), b = dir.appendingPathComponent("b.md")
        try "a".write(to: a, atomically: false, encoding: .utf8); try "b".write(to: b, atomically: false, encoding: .utf8)
        let w = FSEventsWatcher(), got = Collected(); let t = Self.start(w, into: got); defer { t.cancel() }
        w.watch([a.path]); w.watch([a.path]); w.watch([a.path])   // idempotent
        await Self.settleStream()
        w.watch([b.path])                                          // replaces: a is no longer watched
        await Self.settleStream()
        let aBefore = got.changes(for: a.path).count               // events from before the swap (setup writes) do not count
        try "a2".write(to: a, atomically: false, encoding: .utf8)
        try "b2".write(to: b, atomically: false, encoding: .utf8)
        #expect(await Self.waitFor { !got.changes(for: b.path).isEmpty })
        try await Task.sleep(for: .milliseconds(300))
        #expect(got.changes(for: a.path).count == aBefore, "removed from the watched set")
        w.watch([])                                                // empty set: nothing, no crash
        try "b3".write(to: b, atomically: false, encoding: .utf8)
        let n = got.changes(for: b.path).count
        try await Task.sleep(for: .milliseconds(300))
        #expect(got.changes(for: b.path).count == n)
    }
    @Test func watchingAMissingFileOrDirectoryDoesNotCrash() async throws {
        let w = FSEventsWatcher()
        w.watch(["/definitely/not/here/x.md", "/"])
        w.watch([])
    }
    @Test func twoDirectoriesAreBothCovered() async throws {
        let d1 = try Self.tempDir(), d2 = try Self.tempDir()
        defer { try? FileManager.default.removeItem(at: d1); try? FileManager.default.removeItem(at: d2) }
        let a = d1.appendingPathComponent("a.md"), b = d2.appendingPathComponent("b.md")
        try "a".write(to: a, atomically: false, encoding: .utf8); try "b".write(to: b, atomically: false, encoding: .utf8)
        let w = FSEventsWatcher(), got = Collected(); let t = Self.start(w, into: got); defer { t.cancel() }
        w.watch([a.path, b.path]); await Self.settleStream()
        try "a2".write(to: a, atomically: false, encoding: .utf8); try "b2".write(to: b, atomically: false, encoding: .utf8)
        #expect(await Self.waitFor { !got.changes(for: a.path).isEmpty && !got.changes(for: b.path).isEmpty })
    }
    @Test func fakeWatcherDeliversWhatItIsSent() async {
        let f = FakeFileWatcher()
        f.watch(["/a"]); #expect(f.watched == ["/a"])
        f.send(FileChange(path: "/a", kind: .created))
        var it = f.changes.makeAsyncIterator()
        #expect(await it.next() == FileChange(path: "/a", kind: .created))
    }
}
