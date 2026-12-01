import Testing
import Foundation
import WheelhouseCore
@testable import WheelhouseReader

// Shared helpers for the M6 reader tests. Everything is fake (FakeFileProbe / FakeLoader / FakeFileWatcher / fake clock):
// no real disk, no network, no agent, unless a test says so (LiveReloadTests uses a temp dir on purpose).

let rt0 = Date(timeIntervalSince1970: 1_900_000_000)

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var _now: Date
    init(_ d: Date = rt0) { _now = d }
    var now: Date { lock.lock(); defer { lock.unlock() }; return _now }
    func advance(_ s: TimeInterval) { lock.lock(); _now = _now.addingTimeInterval(s); lock.unlock() }
}

enum Fixture {
    /// <repo>/Tests/Fixtures
    static let root: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()   // WheelhouseReaderTests, Tests, WheelhouseReader
        .deletingLastPathComponent().deletingLastPathComponent()                               // Packages, repo
        .appendingPathComponent("Tests/Fixtures")
    static func url(_ rel: String) -> URL { root.appendingPathComponent(rel) }
    static func text(_ rel: String) throws -> String { try String(contentsOf: url(rel), encoding: .utf8) }
}

/// Polls on the main actor (spawned tasks run there too). `seconds` is real time.
@MainActor func waitFor(_ seconds: Double = 5, _ cond: @MainActor () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if cond() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
    return cond()
}

final class LogSink: @unchecked Sendable {
    private let lock = NSLock()
    private var _lines: [String] = []
    var lines: [String] { lock.lock(); defer { lock.unlock() }; return _lines }
    func add(_ s: String) { lock.lock(); _lines.append(s); lock.unlock() }
    var log: ReaderLog { ReaderLog(sink: { [self] in add($0) }) }
}

/// A model wired to fakes. Paths are fake and canonical; `probe`/`loader` are keyed by them.
@MainActor final class ModelRig {
    let grants = FileGrants(), probe = FakeFileProbe(), loader = FakeLoader(), watcher = FakeFileWatcher()
    let diffs = FakeDiffProvider(), urls = FakeURLOpener(), clock = TestClock(), sink = LogSink()
    let model: ReaderModel
    let worktree = "/work/proj"
    init() {
        model = ReaderModel(grants: grants, probe: probe, loader: loader, watcher: watcher, diffs: diffs, urls: urls,
                            clock: { [clock] in clock.now }, log: sink.log)
    }
    /// Registers a regular file in the fakes and opens it as a user-originated link.
    @discardableResult func open(_ path: String, text: String = "# hi\n", line: Int? = nil, origin: OpenOrigin = .terminalLink) -> String? {
        probe.files[path] = .regular
        loader.texts[path] = text
        return model.open(.file(path: path, line: line, column: nil), origin: origin, worktree: worktree)
    }
    func tab(_ id: String?) -> ReaderTab? { model.tabs.first { $0.id == id } }
    func ready(_ id: String?) async -> Bool { await waitFor { self.tab(id)?.load == .ready } }
    func paths() -> [String] { model.tabs.map(\.path) }
}
